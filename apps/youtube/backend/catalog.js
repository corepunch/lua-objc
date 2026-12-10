import {BackendError} from './storage.js';

const CURATED = ['UC_x5XG1OV2P6uZZ5FSM9Ttw', 'UCLA_DiR1FfKNvjuUpBHmylQ',
	'UC7_gcs09iThXybpVgjHZ_7g', 'UCHnyfMqiRRG1u-2MsSQLbXA', 'UCAuUUnT6oDeKwE6v1NGQxug',
	'UCDPM_n1atn2ijUwHd0NNRQw', 'UCKy1dAqELo0zrOtPkf0eTMw', 'UC16niRr50-MSBwiO3YDb3RA'];
const CATEGORIES = {'1': 'Film & Animation', '10': 'Music', '20': 'Gaming', '25': 'News',
	'27': 'Education', '28': 'Science & Technology'};
const DAY = 86400000;
const LIMIT = {curated: 8, subscriptions: 8, uploads: 10, channels: 64};
const image = snippet => snippet.thumbnails?.medium?.url || snippet.thumbnails?.default?.url || null;
function duration(iso) {
	if (typeof iso !== 'string') return null;
	const units = {D: 86400, H: 3600, M: 60, S: 1};
	let seconds = 0;
	for (const match of iso.matchAll(/(\d+)([DHMS])/g)) seconds += Number(match[1]) * units[match[2]];
	if (!seconds) return null;
	const minutes = Math.floor(seconds / 60);
	return (seconds >= 3600 ? `${Math.floor(seconds / 3600)}:${String(minutes % 60).padStart(2, '0')}`
		: String(minutes)) + ':' + String(seconds % 60).padStart(2, '0');
}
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

export async function prune(db, now = Date.now()) {
	const cutoff = new Date(now - 29 * DAY).toISOString();
	for (const table of ['catalog-videos', 'catalog-channels']) {
		const expired = await db.list(table, [{method: 'lessThan', attribute: 'refreshedAt', values: [cutoff]}]);
		for (const row of expired) await db.remove(table, row.$id);
	}
}

async function bound(db, requested) {
	const channels = await db.list('catalog-channels');
	channels.sort((a, b) => Number(requested.includes(b.$id)) - Number(requested.includes(a.$id))
		|| b.refreshedAt.localeCompare(a.refreshedAt) || a.$id.localeCompare(b.$id));
	for (const channel of channels.slice(LIMIT.channels)) {
		for (const video of await db.list('catalog-videos', [db.equal('channelId', channel.$id)]))
			await db.remove('catalog-videos', video.$id);
		await db.remove('catalog-channels', channel.$id);
	}
}

export async function catalog(db, subscriptions = [], now = Date.now()) {
	await prune(db, now);
	const curated = process.env.VIDEOBROWSER_CURATED_CHANNELS?.split(',').map(id => id.trim()).filter(Boolean) || CURATED;
	const channelIds = [...new Set([...curated.slice(0, LIMIT.curated), ...subscriptions.slice(0, LIMIT.subscriptions)])];
	if (!channelIds.length) return {channels: [], videos: []};
	const cached = await db.list('catalog-channels', [db.equal('$id', channelIds)]);
	const stale = channelIds.filter(id => !cached.some(row => row.$id === id && Date.parse(row.refreshedAt) > now - DAY));
	const refreshedAt = new Date(now).toISOString();
	if (stale.length) {
		const channels = await youtube('channels', {part: 'snippet,contentDetails', id: stale.join(','),
			fields: 'items(id,snippet(title,thumbnails),contentDetails/relatedPlaylists/uploads)'});
		const found = new Set(channels.map(channel => channel.id));
		for (const missing of stale.filter(id => !found.has(id))) {
			for (const video of await db.list('catalog-videos', [db.equal('channelId', missing)]))
				await db.remove('catalog-videos', video.$id);
			await db.remove('catalog-channels', missing);
		}
		for (const channel of channels) {
			const uploads = channel.contentDetails?.relatedPlaylists?.uploads;
			if (!uploads) throw new BackendError('YouTube did not return this channel’s uploads.');
			const items = await youtube('playlistItems', {part: 'contentDetails', playlistId: uploads,
				maxResults: LIMIT.uploads, fields: 'items/contentDetails/videoId'});
			const ids = items.map(item => item.contentDetails?.videoId).filter(Boolean);
			const videos = ids.length ? await youtube('videos', {part: 'snippet,contentDetails', id: ids.join(','),
				fields: 'items(id,snippet(title,channelTitle,channelId,thumbnails,publishedAt,categoryId),contentDetails/duration)'}) : [];
			const current = new Set();
			for (const video of videos) {
				const snippet = video.snippet;
				if (!snippet?.title || !snippet.publishedAt || snippet.channelId !== channel.id)
					throw new BackendError('YouTube returned incomplete video metadata.');
				const rowId = 'video-' + video.id;
				current.add(rowId);
				await db.save('catalog-videos', rowId, {videoId: video.id, title: snippet.title, channelId: snippet.channelId,
					channel: snippet.channelTitle, thumbnail: image(snippet), duration: duration(video.contentDetails?.duration),
					category: CATEGORIES[snippet.categoryId] || 'Other', publishedAt: snippet.publishedAt, refreshedAt}, ['read("any")']);
			}
			for (const old of await db.list('catalog-videos', [db.equal('channelId', channel.id)]))
				if (!current.has(old.$id)) await db.remove('catalog-videos', old.$id);
			await db.save('catalog-channels', channel.id,
				{title: channel.snippet.title, thumbnail: image(channel.snippet), uploads, refreshedAt}, ['read("any")']);
		}
	}
	await bound(db, channelIds);
	return {channels: await db.list('catalog-channels', [db.equal('$id', channelIds)]),
		videos: await db.list('catalog-videos', [db.equal('channelId', channelIds)])};
}
