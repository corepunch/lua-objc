import {createHash} from 'node:crypto';
import {BackendError, storage} from './storage.js';
import {catalog} from './catalog.js';

const videoId = value => typeof value === 'string' && /^[\w-]{11}$/.test(value);
const recordId = value => typeof value === 'string' && /^[\w.-]{1,36}$/.test(value);
const channelId = value => typeof value === 'string' && /^[\w-]{1,128}$/.test(value);
const name = value => typeof value === 'string' && value.trim().length > 0 && value.trim().length <= 100;
const idFor = (...parts) => createHash('sha256').update(JSON.stringify(parts)).digest('hex').slice(0, 36);
const topics = new Set(['News', 'Music', 'Gaming', 'Education', 'Science & Technology', 'Film & Animation']);

export default async ({req, res, error: report = console.error}) => {
	const jwt = req.headers['x-appwrite-user-jwt'], key = req.headers['x-appwrite-key'];
	if (!jwt || !key) return res.json({error: 'Authentication required.'}, 401);
	try {
		const db = storage(key);
		let identity;
		try {
			identity = await fetch(process.env.APPWRITE_FUNCTION_API_ENDPOINT + '/account', {
				headers: {'X-Appwrite-Project': process.env.APPWRITE_FUNCTION_PROJECT_ID, 'X-Appwrite-JWT': jwt}});
		} catch (error) {
			if (!(error instanceof TypeError)) throw error;
			throw new BackendError('Could not verify your account.');
		}
		if (!identity.ok) return res.json({error: 'Authentication required.'}, 401);
		const userId = (await identity.json()).$id;
		if (!userId) return res.json({error: 'Authentication required.'}, 401);
		let input;
		try { input = req.bodyJson ?? JSON.parse(req.bodyText || '{}'); }
		catch (error) {
			if (!(error instanceof SyntaxError)) throw error;
			return res.json({error: 'Invalid request.'}, 400);
		}
		if (!input || typeof input !== 'object' || Array.isArray(input))
			return res.json({error: 'Invalid request.'}, 400);
		const {kind, id, value} = input;
		const privateRows = (table, filters = []) => db.list(table, [db.equal('userId', userId), ...filters]);
		const permissions = [`read("user:${userId}")`];
		const invalid = () => res.json({error: 'Invalid request.'}, 400);
		const owned = async (table, rowId) => (await privateRows(table, [db.equal('$id', rowId)]))[0];
		async function put(table, field, itemId, data, remove) {
			const row = (await privateRows(table, [db.equal(field, itemId)]))[0];
			if (remove) {
				if (row) await db.remove(table, row.$id);
				return;
			}
			if (row) return db.update(table, row.$id, data);
			return db.save(table, idFor(table, userId, itemId), {userId, [field]: itemId, ...data}, permissions);
		}
		if (kind === 'catalog') {
			const subscriptions = await privateRows('subscriptions');
			const result = await catalog(db, subscriptions.map(row => row.channelId));
			return res.json({ok: true, ...result});
		}
		if (kind === 'subscription' || kind === 'rating' || kind === 'dismissal') {
			const subscription = kind === 'subscription', rating = kind === 'rating';
			if (!(subscription ? channelId(id) : videoId(id)) ||
				(rating ? !['like', 'dislike', null].includes(value) : typeof value !== 'boolean')) return invalid();
			await put(subscription ? 'subscriptions' : rating ? 'video-ratings' : 'video-dismissals',
				subscription ? 'channelId' : 'videoId', id, rating ? {rating: value} : {},
				rating ? value === null : !value);
			if (subscription && !value) {
				for (const group of await privateRows('subscription-groups')) {
					if (group.channelIds.includes(id))
						await db.update('subscription-groups', group.$id, {channelIds: group.channelIds.filter(item => item !== id)});
				}
			}
		} else if (kind === 'playlist') {
			if (value === null) {
				if (!recordId(id)) return invalid();
				const playlist = await owned('playlists', id);
				if (!playlist) return res.json({error: 'Playlist not found.'}, 404);
				if (playlist.kind === 'watchLater') return res.json({error: 'Watch Later cannot be deleted.'}, 400);
				for (const item of await privateRows('playlist-items', [db.equal('playlistId', id)]))
					await db.remove('playlist-items', item.$id);
				await db.remove('playlists', id);
			} else {
				if (!name(value?.name) || (id != null && !recordId(id))) return invalid();
				if (id) {
					const playlist = await owned('playlists', id);
					if (!playlist || playlist.kind === 'watchLater') return res.json({error: 'Playlist not found.'}, 404);
					await db.update('playlists', id, {name: value.name.trim()});
				} else {
					const row = await db.save('playlists', 'unique()', {userId, name: value.name.trim(), kind: 'playlist'}, permissions);
					return res.json({ok: true, id: row.$id});
				}
			}
		} else if (kind === 'playlist-item' || kind === 'watch-later') {
			if (!videoId(id) || (kind === 'watch-later' ? typeof value !== 'boolean'
				: !recordId(value?.playlistId) || typeof value?.add !== 'boolean')) return invalid();
			let playlistId = value.playlistId;
			const add = kind === 'watch-later' ? value : value.add;
			if (kind === 'watch-later') {
				playlistId = idFor('watch-later', userId);
				await db.save('playlists', playlistId, {userId, name: 'Watch Later', kind: 'watchLater'}, permissions);
			} else if (!await owned('playlists', playlistId)) return res.json({error: 'Playlist not found.'}, 404);
			const item = (await privateRows('playlist-items', [db.equal('playlistId', playlistId), db.equal('videoId', id)]))[0];
			if (add && !item) await db.save('playlist-items', idFor('playlist-item', userId, playlistId, id),
				{userId, playlistId, videoId: id}, permissions);
			if (!add && item) await db.remove('playlist-items', item.$id);
		} else if (kind === 'group') {
			if (id != null && !recordId(id)) return invalid();
			if (value === null) {
				if (!id || !await owned('subscription-groups', id)) return res.json({error: 'Group not found.'}, 404);
				await db.remove('subscription-groups', id);
			} else {
				if (!name(value?.name) || !Array.isArray(value?.channelIds) || value.channelIds.length > 100 ||
					!value.channelIds.every(channelId)) return invalid();
				const subscribed = new Set((await privateRows('subscriptions')).map(row => row.channelId));
				if (!value.channelIds.every(item => subscribed.has(item)))
					return res.json({error: 'Groups can contain only subscribed channels.'}, 400);
				const data = {name: value.name.trim(), channelIds: [...new Set(value.channelIds)]};
				if (id) {
					if (!await owned('subscription-groups', id)) return res.json({error: 'Group not found.'}, 404);
					await db.update('subscription-groups', id, data);
				} else {
					const row = await db.save('subscription-groups', 'unique()', {userId, ...data}, permissions);
					return res.json({ok: true, id: row.$id});
				}
			}
		} else if (kind === 'preferences') {
			if (typeof value?.historyEnabled !== 'boolean' || !Array.isArray(value?.interests) ||
				!value.interests.every(item => topics.has(item))) return invalid();
			await put('preferences', 'userId', userId,
				{historyEnabled: value.historyEnabled, interests: [...new Set(value.interests)]}, false);
			if (!value.historyEnabled) {
				for (const row of await privateRows('watch-events')) await db.remove('watch-events', row.$id);
			}
		} else if (kind === 'history') {
			if (!videoId(id) || !channelId(value?.channelId)) return invalid();
			const preferences = (await privateRows('preferences'))[0];
			if (!preferences?.historyEnabled) return res.json({error: 'History personalization is not enabled.'}, 403);
			const saved = await put('watch-events', 'videoId', id, {channelId: value.channelId, visitedAt: new Date().toISOString()}, false);
			if (!(await privateRows('preferences'))[0]?.historyEnabled) {
				if (saved) await db.remove('watch-events', saved.$id);
				return res.json({error: 'History personalization is not enabled.'}, 403);
			}
			const cutoff = new Date(Date.now() - 30 * 86400000).toISOString();
			for (const row of await privateRows('watch-events', [{method: 'lessThan', attribute: 'visitedAt', values: [cutoff]}]))
				await db.remove('watch-events', row.$id);
		} else if (kind === 'reset-discovery') {
			await put('preferences', 'userId', userId, {historyEnabled: false, interests: []}, false);
			for (const table of ['video-dismissals', 'watch-events'])
				for (const row of await privateRows(table)) await db.remove(table, row.$id);
		} else return invalid();
		return res.json({ok: true});
	} catch (error) {
		if (!(error instanceof BackendError)) throw error;
		report(error.message);
		return res.json({error: error.message}, 502);
	}
};
