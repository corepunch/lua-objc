import assert from 'node:assert/strict';
import {maintain, prune, videos} from './catalog.js';
import {BackendError, storage} from './storage.js';
import {recommendations} from './recommendations.js';
const candidates = Array.from({length: 1000}, (_, index) => ({
	$id: 'video-' + String(index).padStart(11, '0'), videoId: String(index).padStart(11, '0'),
	channelId: 'channel-' + Math.floor(index / 10), title: 'Video', channel: 'Channel',
	category: index >= 900 ? 'Education' : 'Music', publishedAt: '2026-12-01T00:00:00Z',
}));
const profile = {subscriptions: [{channelId: 'channel-99'}], ratings: [{videoId: candidates[980].videoId, rating: 'like'},
	{videoId: candidates[991].videoId, rating: 'dislike'}], dismissals: [{videoId: candidates[992].videoId}],
	preferences: [{historyEnabled: false, interests: ['Education']}],
	history: [{videoId: candidates[970].videoId, channelId: 'channel-97'}]};
let ranked = recommendations(candidates, profile, candidates[990].videoId);
assert.equal(ranked.length, 24, 'the entire 1,000-video catalog produces a bounded response');
assert.equal(ranked[0].id, candidates[993].videoId, 'subscriptions beyond the first database page rank first');
assert.equal(ranked[3].id, candidates[980].videoId, 'liked channels rank ahead of interests');
assert.ok(!ranked.some(row => [990, 991, 992].some(index => row.id === candidates[index].videoId)),
	'current, disliked and dismissed videos are excluded');
assert.ok(ranked.every(row => ranked.filter(item => item.channelId === row.channelId).length <= 3));
assert.ok(ranked.every(row => !('$id' in row) && !('score' in row) && !('reason' in row)),
	'response contains video metadata, not internal ranking or database fields');
assert.equal(ranked[0].thumbnail, `https://i.ytimg.com/vi/${ranked[0].id}/mqdefault.jpg`,
	'recommendation thumbnail URLs are derived from video IDs');
for (const id of ['_NQXAC9IVRw', '-NQXAC9IVRw']) {
	const [row] = recommendations([{videoId: id, title: 'Video', channelId: 'channel',
		channel: 'Channel', publishedAt: '2026-01-01T00:00:00Z'}], {});
	assert.equal(row.thumbnail, `https://i.ytimg.com/vi/${id}/mqdefault.jpg`,
		'thumbnail URLs preserve valid leading underscores and hyphens');
}
const watched = [
	{videoId: 'oldwatched00', channelId: 'watched', title: 'Watched', publishedAt: '2020-01-01T00:00:00Z'},
	{videoId: 'newupload00', channelId: 'watched', title: 'New upload', publishedAt: '2026-12-11T00:00:00Z'},
	{videoId: 'neutral0000', channelId: 'neutral', title: 'Neutral', publishedAt: '2026-12-12T00:00:00Z'},
];
const watchedProfile = {preferences: [{historyEnabled: false}], history: [{videoId: 'oldwatched00', channelId: 'watched'}]};
assert.equal(recommendations(watched, watchedProfile)[0].id, 'neutral0000', 'history has no effect without consent');
watchedProfile.preferences[0].historyEnabled = true;
ranked = recommendations(watched, watchedProfile);
assert.equal(ranked[0].id, 'newupload00', 'a fresh upload from a watched channel is recommended');
assert.ok(!ranked.some(row => row.id === 'oldwatched00'), 'consented history prevents recommending the watched video again');
assert.deepEqual(recommendations([], {}), []);
assert.equal(candidates[993].id, undefined, 'ranking does not mutate catalog records');
const now = Date.parse('2026-12-10T00:00:00Z'), day = 86400000;
process.env.YOUTUBE_API_KEY = 'fixture-secret';
process.env.VIDEOBROWSER_CURATED_CHANNELS = 'UC-curated';
const tables = {'catalog-channels': [], 'catalog-videos': []}, calls = [], listCalls = [], removals = [];
const db = {
	equal: (attribute, value) => ({method: 'equal', attribute, values: Array.isArray(value) ? value : [value]}),
	list: async (table, filters = []) => {
		listCalls.push({table, filters});
		return tables[table].filter(row => filters.every(query =>
			query.method === 'lessThan' ? row[query.attribute] < query.values[0] : query.values.includes(row[query.attribute])));
	},
	save: async (table, id, data, permissions) => {
		assert.match(id, /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,35}$/, 'storage IDs meet Appwrite constraints');
		const old = tables[table].find(row => row.$id === id);
		if (old) Object.assign(old, data); else tables[table].push({$id: id, ...data, $permissions: permissions});
	},
	remove: async (table, id) => {
		removals.push({table, id});
		tables[table] = tables[table].filter(row => row.$id !== id);
	},
};
let declined = false, missing = new Set(), brokenUploads = new Set(), activePlaylistChannel = '';
const videoChannels = new Map();
const uploadsFor = channelId => {
	if (channelId === 'UC-curated') return ['jNQXAC9IVRw', '_NQXAC9IVRw', '-NQXAC9IVRw'];
	if (channelId === 'UC-imported') return ['newupload00', 'newupload01', 'newupload02'];
	if (channelId === 'UC-good') return ['goodvideo01'];
	return ['video000001'];
};
global.fetch = async (url, options) => {
	calls.push({url, options});
	assert.equal(options.headers['X-Goog-Api-Key'], 'fixture-secret');
	assert.ok(!url.includes('fixture-secret'), 'the key is never in URLs');
	if (declined) return {ok: false};
	const parsed = new URL(url), endpoint = parsed.pathname.split('/').at(-1);
	let items;
	if (endpoint === 'channels') items = parsed.searchParams.get('id').split(',').filter(id => !missing.has(id)).map(id =>
		({id, snippet: {title: 'Channel', thumbnails: {}}}));
	if (endpoint === 'playlistItems') {
		assert.equal(parsed.searchParams.get('maxResults'), '10');
		const playlist = parsed.searchParams.get('playlistId');
		assert.ok(playlist.startsWith('UU'), 'the uploads playlist is derived from the channel ID');
		activePlaylistChannel = 'UC' + playlist.slice(2);
		if (brokenUploads.has(activePlaylistChannel)) return {ok: false};
		items = uploadsFor(activePlaylistChannel).map(videoId => {
			videoChannels.set(videoId, activePlaylistChannel);
			return {contentDetails: {videoId}};
		});
	}
	if (endpoint === 'videos') {
		assert.equal(parsed.searchParams.get('part'), 'snippet', 'video metadata requests do not fetch duration');
		assert.ok(!parsed.searchParams.get('fields').includes('contentDetails'));
		assert.ok(!parsed.searchParams.get('fields').includes('thumbnails'), 'video thumbnail URLs are not fetched for storage');
		items = parsed.searchParams.get('id').split(',').map(id => ({id,
			snippet: {title: 'Me at the zoo', channelId: videoChannels.get(id) || activePlaylistChannel,
				channelTitle: 'Channel', thumbnails: {}, publishedAt: '2005-04-23T00:00:00Z', categoryId: '27'}}));
	}
	return {ok: true, json: async () => ({items})};
};
let result = await videos(db, [], now);
assert.equal(result[0].title, 'Me at the zoo');
assert.equal('duration' in result[0], false);
assert.equal(result[0].category, 'Education');
assert.deepEqual(Object.keys(tables['catalog-videos'][0]).sort(), ['$id', '$permissions', 'category', 'channelId', 'publishedAt', 'title'],
	'a video row stores only what cannot be derived from its ID or channel');
assert.equal(tables['catalog-videos'][0].$id, 'vjNQXAC9IVRw', 'the row ID is v plus the YouTube ID');
assert.equal(tables['catalog-videos'][0].$permissions, undefined, 'rows rely on the table permission');
assert.deepEqual(Object.keys(tables['catalog-channels'][0]).sort(), ['$id', '$permissions', 'refreshedAt', 'thumbnail', 'title'],
	'a channel row does not store its derivable uploads playlist');
assert.deepEqual(result.map(video => video.videoId), ['jNQXAC9IVRw', '_NQXAC9IVRw', '-NQXAC9IVRw'],
	'YouTube IDs, including leading special characters, are preserved separately from storage IDs');
const count = calls.length;
await videos(db, [], now + day / 2);
assert.equal(calls.length, count, 'fresh metadata avoids repeated YouTube quota');
for (let index = 0; index < 70; index++)
	tables['catalog-channels'].push({$id: 'other-' + index, refreshedAt: new Date(now).toISOString()});
tables['catalog-videos'] = Array.from({length: 1001}, (_, index) => ({
	$id: 'v' + String(index).padStart(11, '0'), channelId: 'imported', publishedAt: '2026-12-01T00:00:00Z',
}));
listCalls.length = 0;
removals.length = 0;
result = await videos(db, [], now + day / 2);
assert.equal(result.length, 1001, 'a request does not trim a full catalog');
assert.equal(removals.length, 0, 'a request performs no catalog maintenance');
assert.ok(listCalls.filter(call => call.table === 'catalog-channels').every(call =>
	call.filters.some(filter => filter.method === 'equal' && filter.attribute === '$id')),
	'a request never lists the whole channel table');

const missingChannel = {$id: 'UC-missing', refreshedAt: new Date(now - 2 * day).toISOString()};
tables['catalog-channels'].push(missingChannel, {$id: 'UC-other', refreshedAt: new Date(now).toISOString()});
tables['catalog-videos'].push(
	{$id: 'vmissing0000', channelId: 'UC-missing', publishedAt: '2026-01-01T00:00:00Z'},
	{$id: 'vother000000', channelId: 'UC-other', publishedAt: '2026-01-01T00:00:00Z'});
missing = new Set(['UC-missing']);
result = await videos(db, ['UC-missing'], now + 2 * day);
assert.ok(!result.some(row => row.channelId === 'UC-missing'), 'unavailable channels do not leave stale videos');
assert.ok(!tables['catalog-channels'].some(row => row.$id === 'UC-missing'));
assert.ok(tables['catalog-channels'].some(row => row.$id === 'UC-other'),
	'unavailable channels are removed without deleting other catalog channels');
assert.ok(tables['catalog-videos'].some(row => row.$id === 'vother000000'));
missing.clear();

const storedBeforeFailure = tables['catalog-videos'].length;
const reports = [];
declined = true;
result = await videos(db, [], now + 4 * day, message => reports.push(message));
assert.equal(result.length, storedBeforeFailure, 'YouTube outages still return the stored catalog');
assert.equal(reports.length, 1, 'a declined request is reported');
assert.match(reports[0], /YouTube declined/);
declined = false;
delete process.env.YOUTUBE_API_KEY;
reports.length = 0;
result = await videos(db, [], now + 4 * day, message => reports.push(message));
assert.equal(result.length, storedBeforeFailure, 'missing YouTube configuration still returns stored videos');
assert.equal(reports.length, 1);
assert.match(reports[0], /missing its YouTube configuration/);
process.env.YOUTUBE_API_KEY = 'fixture-secret';

process.env.VIDEOBROWSER_CURATED_CHANNELS = 'UC-broken,UC-good';
tables['catalog-channels'] = [];
tables['catalog-videos'] = [];
brokenUploads = new Set(['UC-broken']);
reports.length = 0;
result = await videos(db, [], now, message => reports.push(message));
assert.ok(result.some(row => row.channelId === 'UC-good'), 'a healthy channel refresh proceeds after another fails');
assert.equal(reports.length, 1, 'a failed channel refresh is reported once');
assert.ok(!tables['catalog-channels'].some(row => row.$id === 'UC-broken'), 'failed channels are not marked refreshed');
brokenUploads.clear();

process.env.VIDEOBROWSER_CURATED_CHANNELS = 'UC-curated';
tables['catalog-channels'] = Array.from({length: 70}, (_, index) => ({
	$id: 'UCmaintain-' + String(index).padStart(2, '0'), refreshedAt: new Date(now).toISOString(),
}));
tables['catalog-videos'] = Array.from({length: 1001}, (_, index) => ({
	$id: 'v' + String(index).padStart(11, '0'), channelId: 'imported', publishedAt: '2026-12-01T00:00:00Z',
}));
let maintained = await maintain(db, now);
assert.equal(maintained.channels, 71, 'maintenance does not reduce the catalog to the old 64-channel limit');
assert.equal(maintained.videos, 1000, 'maintenance retains exactly the video bound');
assert.ok(!tables['catalog-videos'].some(row => row.$id === 'v' + String(1000).padStart(11, '0')),
	'the deterministic catalog bound evicts only overflow');

tables['catalog-videos'] = [{$id: 'vexpired0000', channelId: 'expired-channel', publishedAt: '2026-01-01T00:00:00Z'}];
tables['catalog-channels'] = [{$id: 'expired-channel', refreshedAt: new Date(now - 30 * day).toISOString()}];
process.env.VIDEOBROWSER_CURATED_CHANNELS = '';
maintained = await maintain(db, now);
assert.equal(maintained.videos, 0, 'maintenance prunes the videos of expired channels');
assert.equal(maintained.channels, 0, 'maintenance prunes expired channels');
assert.equal(tables['catalog-videos'].some(row => row.$id === 'vexpired0000'), false);
assert.equal(tables['catalog-channels'].some(row => row.$id === 'expired-channel'), false);
await prune(db, now);

tables['catalog-channels'] = [{$id: 'UC-imported', refreshedAt: new Date(now - 2 * day).toISOString()}];
tables['catalog-videos'] = [{$id: 'voldseed0000', channelId: 'UC-imported', publishedAt: '2005-04-23T00:00:00Z'}];
maintained = await maintain(db, now);
assert.equal(maintained.videos, 4, 'maintenance discovers new uploads from imported channels');
assert.ok(tables['catalog-videos'].some(row => row.$id === 'voldseed0000'),
	'refresh revalidates imported videos instead of deleting all but recent uploads');
assert.equal(tables['catalog-channels'].find(row => row.$id === 'UC-imported').refreshedAt, new Date(now).toISOString());

declined = true;
tables['catalog-channels'] = [{$id: 'UC-stale', refreshedAt: new Date(now - 2 * day).toISOString()}];
await assert.rejects(maintain(db, now), BackendError, 'maintenance propagates quota and API failures');
declined = false;

process.env.VIDEOBROWSER_CURATED_CHANNELS = 'UC-curated';
global.fetch = async () => ({status: 400, text: async () => JSON.stringify({message: 'Invalid rowId parameter'})});
await assert.rejects(storage({'X-Appwrite-Key': 'fixture-secret'}).save('catalog-videos', '_NQXAC9IVRw', {}),
	/Could not save catalog metadata: Invalid rowId parameter/, 'public catalog validation errors are diagnosable');
console.log('Catalog freshness, retention, availability and quota regressions passed.');
