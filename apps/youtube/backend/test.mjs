import assert from 'node:assert/strict';
process.env.APPWRITE_FUNCTION_API_ENDPOINT = 'https://appwrite.test/v1';
process.env.APPWRITE_FUNCTION_PROJECT_ID = 'project';
const {default: run} = await import('./main.js');
const calls = [], tables = new Map();
let nextId = 0, rejected = false, disableDuringHistory = false;
const rows = table => {
	if (!tables.has(table)) tables.set(table, []);
	return tables.get(table);
};
const response = (status, data) => ({status, text: async () => JSON.stringify(data)});
global.fetch = async (url, options) => {
	calls.push({url, options});
	if (url.endsWith('/account')) return {ok: !rejected, json: async () => ({$id: 'alice'})};
	const parsed = new URL(url), parts = parsed.pathname.split('/');
	const table = parts[parts.indexOf('tables') + 1], id = parts[parts.indexOf('rows') + 1];
	const records = rows(table);
	if (options.method === 'GET') {
		let matches = records;
		for (const [, value] of parsed.searchParams) {
			const query = JSON.parse(value);
			if (query.method === 'equal') matches = matches.filter(row => query.values.includes(row[query.attribute]));
			if (query.method === 'limit') matches = matches.slice(0, query.values[0]);
			if (query.method === 'lessThan') matches = matches.filter(row => row[query.attribute] < query.values[0]);
		}
		return response(200, {rows: matches});
	}
	if (options.method === 'POST') {
		const body = JSON.parse(options.body);
		const rowId = body.rowId === 'unique()' ? 'generated-' + ++nextId : body.rowId;
		if (records.some(row => row.$id === rowId)) return response(409, {});
		const row = {$id: rowId, ...body.data, $permissions: body.permissions};
		records.push(row);
		if (table === 'watch-events' && disableDuringHistory)
			rows('preferences')[0].historyEnabled = false;
		return response(201, row);
	}
	const index = records.findIndex(row => row.$id === id);
	if (index < 0) return response(404, {});
	if (options.method === 'DELETE') { records.splice(index, 1); return response(204, null); }
	Object.assign(records[index], JSON.parse(options.body).data);
	return response(200, records[index]);
};
const res = {json: (data, status = 200) => ({data, status})};
const invoke = (kind, id, value) => run({req: {headers: {'x-appwrite-user-id': 'bob',
	'x-appwrite-user-jwt': 'jwt', 'x-appwrite-key': 'key'}, bodyJson: {kind, id, value, userId: 'bob'}}, res});
const video = 'M7lc1UVf-VE';
assert.equal((await invoke('rating', video, 'like')).status, 200);
assert.equal(rows('video-ratings')[0].userId, 'alice');
assert.deepEqual(rows('video-ratings')[0].$permissions, ['read("user:alice")']);
assert.equal(calls[0].options.headers['X-Appwrite-JWT'], 'jwt');
await invoke('rating', video, 'dislike');
assert.equal(rows('video-ratings').length, 1);
assert.equal(rows('video-ratings')[0].rating, 'dislike');
await invoke('rating', video, null);
assert.equal(rows('video-ratings').length, 0);
const count = calls.length;
assert.equal((await invoke('rating', 'bad', 'like')).status, 400);
assert.equal(calls.length, count + 1, 'invalid inputs never reach the database');
assert.equal((await run({req: {headers: {}, bodyJson: {}}, res})).status, 401);
rejected = true;
assert.equal((await invoke('rating', video, 'like')).status, 401);
rejected = false;
assert.equal((await invoke('playlist', null, {name: '   '})).status, 400);
const playlistId = (await invoke('playlist', null, {name: ' Lessons '})).data.id;
assert.equal(rows('playlists')[0].name, 'Lessons');
await invoke('playlist-item', video, {playlistId, add: true});
await invoke('playlist-item', video, {playlistId, add: true});
assert.equal(rows('playlist-items').length, 1, 'saving twice is idempotent');
rows('playlists').push({$id: 'bobs-playlist', userId: 'bob', name: 'Private', kind: 'playlist'});
rows('playlist-items').push({$id: 'bobs-item', userId: 'bob', playlistId: 'bobs-playlist', videoId: video});
assert.equal((await invoke('playlist-item', video, {playlistId: 'bobs-playlist', add: true})).status, 404);
assert.equal((await invoke('playlist', 'bobs-playlist', null)).status, 404);
await invoke('playlist', playlistId, {name: 'Renamed'});
assert.equal(rows('playlists')[0].name, 'Renamed');
await invoke('playlist', playlistId, null);
assert.equal(rows('playlist-items').length, 1, 'deleting a playlist removes only its owner’s items');
assert.equal(rows('playlist-items')[0].userId, 'bob');
await invoke('watch-later', video, true);
await invoke('watch-later', video, true);
assert.equal(rows('playlist-items').filter(row => row.userId === 'alice').length, 1);
const later = rows('playlists').find(row => row.kind === 'watchLater');
assert.equal((await invoke('playlist', later.$id, null)).status, 400);
await invoke('watch-later', video, false);
assert.equal(rows('playlist-items').filter(row => row.userId === 'alice').length, 0);
await invoke('subscription', 'UC-example', true);
const groupId = (await invoke('group', null, {name: 'Learning', channelIds: ['UC-example', 'UC-example']})).data.id;
assert.deepEqual(rows('subscription-groups')[0].channelIds, ['UC-example']);
assert.equal((await invoke('group', groupId, {name: 'Learning', channelIds: ['UC-unsubscribed']})).status, 400);
rows('subscription-groups').push({$id: 'bobs-group', userId: 'bob', name: 'Private', channelIds: ['UC-example']});
assert.equal((await invoke('group', 'bobs-group', null)).status, 404);
await invoke('subscription', 'UC-example', false);
assert.deepEqual(rows('subscription-groups')[0].channelIds, [], 'unsubscribing removes group membership');
assert.deepEqual(rows('subscription-groups')[1].channelIds, ['UC-example']);
assert.equal((await invoke('history', video, {channelId: 'UC-example'})).status, 403, 'history is opt-in');
await invoke('preferences', null, {historyEnabled: true, interests: ['Education']});
await invoke('history', video, {channelId: 'UC-example'});
assert.equal(rows('watch-events').length, 1);
assert.equal(rows('watch-events')[0].channelId, 'UC-example');
rows('watch-events').push({$id: 'bobs-history', userId: 'bob', videoId: video, channelId: 'UC-example'});
await invoke('preferences', null, {historyEnabled: false, interests: ['Education']});
assert.deepEqual(rows('watch-events').map(row => row.userId), ['bob'], 'disabling history deletes only your history');
assert.equal((await invoke('preferences', null, {historyEnabled: true, interests: ['Unknown']})).status, 400);
await invoke('dismissal', video, true);
await invoke('dismissal', video, true);
assert.equal(rows('video-dismissals').length, 1);
await invoke('reset-discovery', null, null);
assert.equal(rows('video-dismissals').length, 0);
assert.deepEqual(rows('preferences')[0].interests, []);
assert.equal(rows('preferences')[0].historyEnabled, false);
await invoke('preferences', null, {historyEnabled: true, interests: []});
disableDuringHistory = true;
assert.equal((await invoke('history', video, {channelId: 'UC-example'})).status, 403);
assert.equal(rows('watch-events').some(row => row.userId === 'alice'), false, 'in-flight history cannot reappear after opting out');
assert.equal(rows('playlists').find(row => row.$id === 'bobs-playlist').userId, 'bob');
for (const call of calls.filter(call => call.options.method === 'GET' && call.url.includes('/rows?')))
	assert.match(call.url, /userId/, 'every private read is scoped to the authenticated user');
for (const table of tables.values())
	for (const row of table.filter(row => row.userId === 'alice'))
		assert.deepEqual(row.$permissions, ['read("user:alice")']);
console.log('Backend ownership, library, groups, preferences and history regressions passed.');
