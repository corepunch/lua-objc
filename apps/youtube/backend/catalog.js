import {readFileSync} from 'node:fs';
import {BackendError} from './storage.js';

const CURATED = ['UC_x5XG1OV2P6uZZ5FSM9Ttw', 'UCLA_DiR1FfKNvjuUpBHmylQ',
	'UC7_gcs09iThXybpVgjHZ_7g', 'UCHnyfMqiRRG1u-2MsSQLbXA', 'UCAuUUnT6oDeKwE6v1NGQxug',
	'UCDPM_n1atn2ijUwHd0NNRQw', 'UCKy1dAqELo0zrOtPkf0eTMw', 'UC16niRr50-MSBwiO3YDb3RA'];
const CATEGORIES = JSON.parse(readFileSync(new URL('./categories.json', import.meta.url), 'utf8'));
const DAY = 86400000;
const LIMIT = {curated: 8, personal: 16, uploads: 10, channels: 1000, videos: 1000, maintenance: 64, concurrent: 8};
const image = snippet => snippet.thumbnails?.medium?.url || snippet.thumbnails?.default?.url || null;
async function youtube(path, parameters) {
	const key = process.env.YOUTUBE_API_KEY;
	if (!key) throw new BackendError('The discovery catalog is missing its YouTube configuration.');
	const params = new URLSearchParams(parameters);
	let response;
	try {
		response = await fetch('https://www.googleapis.com/youtube/v3/' + path + '?' + params, {
			headers: {'X-Goog-Api-Key': key}, signal: AbortSignal.timeout(20000)});
	} catch (error) {
		if (!(error instanceof TypeError) && error.name !== 'TimeoutError') throw error;
		throw new BackendError('Could not reach YouTube to refresh discovery.');
	}
	if (!response.ok) throw new BackendError('YouTube declined the discovery refresh. Check its API configuration and quota.');
	let data;
	try { data = await response.json(); }
	catch (error) {
		if (!(error instanceof SyntaxError)) throw error;
		throw new BackendError('YouTube returned an unreadable discovery response.');
	}
	if (!Array.isArray(data.items)) throw new BackendError('YouTube returned an unreadable discovery response.');
	return data.items;
}

// Catalog rows hold only what cannot be derived: a video's row ID is "v" +
// its YouTube ID, a channel's uploads playlist is "UU" + its ID after "UC",
// and thumbnails are built from IDs. Rows carry no permissions of their own;
// the tables' read("any") makes them public.
const rowId = videoId => 'v' + videoId;
const uploadsOf = channelId => 'UU' + channelId.slice(2);

async function removeChannel(db, channelId) {
	for (const video of await db.list('catalog-videos', [db.equal('channelId', channelId)]))
		await db.remove('catalog-videos', video.$id);
	await db.remove('catalog-channels', channelId);
}

export async function prune(db, now = Date.now()) {
	const cutoff = new Date(now - 29 * DAY).toISOString();
	for (const channel of await db.list('catalog-channels', [{method: 'lessThan', attribute: 'refreshedAt', values: [cutoff]}]))
		await removeChannel(db, channel.$id);
}

async function bound(db, requested) {
	const channels = await db.list('catalog-channels');
	channels.sort((a, b) => Number(requested.includes(b.$id)) - Number(requested.includes(a.$id))
		|| b.refreshedAt.localeCompare(a.refreshedAt) || a.$id.localeCompare(b.$id));
	for (const channel of channels.slice(LIMIT.channels)) await removeChannel(db, channel.$id);
	const videos = await db.list('catalog-videos');
	videos.sort((a, b) => b.publishedAt.localeCompare(a.publishedAt) || a.$id.localeCompare(b.$id));
	for (const video of videos.slice(LIMIT.videos)) await db.remove('catalog-videos', video.$id);
}

async function refresh(db, channelIds, now, report) {
	const cached = [];
	for (let offset = 0; offset < channelIds.length; offset += 100)
		cached.push(...await db.list('catalog-channels', [db.equal('$id', channelIds.slice(offset, offset + 100))]));
	const stale = channelIds.filter(id => !cached.some(row => row.$id === id && Date.parse(row.refreshedAt) > now - DAY));
	if (!stale.length) return;
	const refreshedAt = new Date(now).toISOString();
	const channels = [];
	for (let offset = 0; offset < stale.length; offset += 50)
		channels.push(...await youtube('channels', {part: 'snippet', id: stale.slice(offset, offset + 50).join(','),
			fields: 'items(id,snippet(title,thumbnails))'}));
	const found = new Set(channels.map(channel => channel.id));
	for (const missing of stale.filter(id => !found.has(id))) await removeChannel(db, missing);
	async function refreshChannel(channel) {
		const items = await youtube('playlistItems', {part: 'contentDetails', playlistId: uploadsOf(channel.id),
			maxResults: LIMIT.uploads, fields: 'items/contentDetails/videoId'});
		const previous = await db.list('catalog-videos', [db.equal('channelId', channel.id)]);
		const ids = [...new Set([...items.map(item => item.contentDetails?.videoId).filter(Boolean),
			...previous.map(video => video.$id.slice(1))])];
		const videos = [];
		for (let offset = 0; offset < ids.length; offset += 50)
			videos.push(...await youtube('videos', {part: 'snippet', id: ids.slice(offset, offset + 50).join(','),
				fields: 'items(id,snippet(title,channelId,publishedAt,categoryId))'}));
		const current = new Set();
		for (const video of videos) {
			const snippet = video.snippet;
			if (!snippet?.title || !snippet.publishedAt || snippet.channelId !== channel.id)
				throw new BackendError('YouTube returned incomplete video metadata.');
			current.add(rowId(video.id));
			await db.save('catalog-videos', rowId(video.id), {title: snippet.title, channelId: snippet.channelId,
				category: CATEGORIES[snippet.categoryId] || 'Other', publishedAt: snippet.publishedAt});
		}
		for (const old of previous)
			if (!current.has(old.$id)) await db.remove('catalog-videos', old.$id);
		await db.save('catalog-channels', channel.id,
			{title: channel.snippet.title, thumbnail: image(channel.snippet), refreshedAt});
	}
	for (let offset = 0; offset < channels.length; offset += LIMIT.concurrent) {
		const settled = await Promise.allSettled(channels.slice(offset, offset + LIMIT.concurrent).map(refreshChannel));
		let failure;
		for (const result of settled) {
			if (result.status !== 'rejected') continue;
			if (result.reason instanceof BackendError) report(result.reason.message);
			else failure ??= result.reason;
		}
		if (failure) throw failure;
	}
}

export async function videos(db, personal = [], now = Date.now(), report = () => {}) {
	const curated = process.env.VIDEOBROWSER_CURATED_CHANNELS?.split(',').map(id => id.trim()).filter(Boolean) || CURATED;
	const channelIds = [...new Set([...curated.slice(0, LIMIT.curated), ...personal.slice(0, LIMIT.personal)])];
	try { await refresh(db, channelIds, now, report); }
	catch (error) {
		if (!(error instanceof BackendError)) throw error;
		report(error.message);
	}
	return (await db.list('catalog-videos')).map(({$id, title, channelId, category, publishedAt}) =>
		({videoId: $id.slice(1), title, channelId, category, publishedAt}));
}

// Channel titles for the few channels in a response.
export async function titles(db, channelIds) {
	const ids = [...new Set(channelIds)], result = new Map();
	for (let offset = 0; offset < ids.length; offset += 100)
		for (const row of await db.list('catalog-channels', [db.equal('$id', ids.slice(offset, offset + 100))]))
			result.set(row.$id, row.title);
	return result;
}

export async function maintain(db, now = Date.now(), report = () => {}) {
	await prune(db, now);
	const curated = process.env.VIDEOBROWSER_CURATED_CHANNELS?.split(',').map(id => id.trim()).filter(Boolean) || CURATED;
	const cached = await db.list('catalog-channels');
	cached.sort((a, b) => a.refreshedAt.localeCompare(b.refreshedAt) || a.$id.localeCompare(b.$id));
	const channelIds = [...new Set([...curated.slice(0, LIMIT.curated),
		...cached.slice(0, LIMIT.maintenance).map(row => row.$id)])];
	await refresh(db, channelIds, now, report);
	await bound(db, curated);
	return {channels: (await db.list('catalog-channels')).length, videos: (await db.list('catalog-videos')).length};
}
