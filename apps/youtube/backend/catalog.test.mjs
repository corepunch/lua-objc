import assert from 'node:assert/strict';
import {catalog, prune} from './catalog.js';
import {BackendError, storage} from './storage.js';
const now = Date.parse('2026-12-10T00:00:00Z'), day = 86400000;
process.env.YOUTUBE_API_KEY = 'fixture-secret';
process.env.VIDEOBROWSER_CURATED_CHANNELS = 'UC-curated';
const tables = {'catalog-channels': [], 'catalog-videos': []}, calls = [];
const db = {
	equal: (attribute, value) => ({method: 'equal', attribute, values: Array.isArray(value) ? value : [value]}),
	list: async (table, filters = []) => tables[table].filter(row => filters.every(query =>
		query.method === 'lessThan' ? row[query.attribute] < query.values[0] : query.values.includes(row[query.attribute]))),
	save: async (table, id, data, permissions) => {
		assert.match(id, /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,35}$/, 'storage IDs meet Appwrite constraints');
		const old = tables[table].find(row => row.$id === id);
		if (old) Object.assign(old, data); else tables[table].push({$id: id, ...data, $permissions: permissions});
	},
	remove: async (table, id) => { tables[table] = tables[table].filter(row => row.$id !== id); },
};
let missing = false, declined = false;
global.fetch = async (url, options) => {
	calls.push({url, options});
	assert.equal(options.headers['X-Goog-Api-Key'], 'fixture-secret');
	assert.ok(!url.includes('fixture-secret'), 'the key is never in URLs');
	if (declined) return {ok: false};
	const parsed = new URL(url), endpoint = parsed.pathname.split('/').at(-1);
	let items;
	if (endpoint === 'channels') items = missing ? [] : parsed.searchParams.get('id').split(',').map(id =>
		({id, snippet: {title: 'Channel', thumbnails: {}}, contentDetails: {relatedPlaylists: {uploads: id + '-uploads'}}}));
	if (endpoint === 'playlistItems') {
		assert.equal(parsed.searchParams.get('maxResults'), '10');
		items = ['jNQXAC9IVRw', '_NQXAC9IVRw', '-NQXAC9IVRw'].map(videoId => ({contentDetails: {videoId}}));
	}
	if (endpoint === 'videos') items = parsed.searchParams.get('id').split(',').map(id => ({id,
		snippet: {title: 'Me at the zoo', channelId: 'UC-curated', channelTitle: 'Channel',
			thumbnails: {}, publishedAt: '2005-04-23T00:00:00Z', categoryId: '27'}, contentDetails: {duration: 'PT19S'}}));
	return {ok: true, json: async () => ({items})};
};
let result = await catalog(db, [], now);
assert.equal(result.videos[0].title, 'Me at the zoo');
assert.equal(result.videos[0].duration, '0:19');
assert.equal(result.videos[0].category, 'Education');
assert.deepEqual(result.videos[0].$permissions, ['read("any")']);
assert.deepEqual(result.videos.map(video => video.videoId), ['jNQXAC9IVRw', '_NQXAC9IVRw', '-NQXAC9IVRw'],
	'YouTube IDs, including leading special characters, are preserved separately from storage IDs');
const count = calls.length;
await catalog(db, [], now + day / 2);
assert.equal(calls.length, count, 'fresh metadata avoids repeated YouTube quota');
for (let index = 0; index < 70; index++)
	tables['catalog-channels'].push({$id: 'other-' + index, refreshedAt: new Date(now).toISOString()});
await catalog(db, [], now + day / 2);
assert.equal(tables['catalog-channels'].length, 64, 'the shared catalog has a global channel bound');
assert.ok(tables['catalog-channels'].some(row => row.$id === 'UC-curated'), 'the requested channel stays available');
tables['catalog-videos'].push({$id: 'expired', refreshedAt: new Date(now - 30 * day).toISOString()});
tables['catalog-channels'].push({$id: 'expired', refreshedAt: new Date(now - 30 * day).toISOString()});
await prune(db, now);
assert.equal(tables['catalog-videos'].some(row => row.$id === 'expired'), false);
missing = true;
result = await catalog(db, [], now + 2 * day);
assert.equal(result.videos.length, 0, 'unavailable channels do not leave stale videos');
assert.equal(result.channels.length, 0);
declined = true;
await assert.rejects(catalog(db, [], now), BackendError, 'quota and API failures are explicit');
delete process.env.YOUTUBE_API_KEY;
await assert.rejects(catalog(db, [], now), /missing its YouTube configuration/);
global.fetch = async () => ({status: 400, text: async () => JSON.stringify({message: 'Invalid rowId parameter'})});
await assert.rejects(storage('fixture-secret').save('catalog-videos', '_NQXAC9IVRw', {}, []),
	/Could not save catalog metadata: Invalid rowId parameter/, 'public catalog validation errors are diagnosable');
await assert.rejects(storage('fixture-secret').save('playlists', 'fixture', {}, []),
	/^Error: Could not save the record\.$/, 'private record errors do not expose database details');
console.log('Catalog freshness, retention, availability and quota regressions passed.');
