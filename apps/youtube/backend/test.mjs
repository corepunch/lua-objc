import assert from 'node:assert/strict';
process.env.APPWRITE_FUNCTION_API_ENDPOINT = 'https://appwrite.test/v1';
process.env.APPWRITE_FUNCTION_PROJECT_ID = 'project';
process.env.YOUTUBE_API_KEY = 'fixture-key';
process.env.VIDEOBROWSER_CURATED_CHANNELS = '';
const {default: run} = await import('./main.js');
const calls = [], tables = new Map();
let rejected = false;
const rows = table => {
	if (!tables.has(table)) tables.set(table, []);
	return tables.get(table);
};
const response = (status, data) => ({status, text: async () => JSON.stringify(data)});
// Appwrite in memory. A request with a JWT sees only the rows its user may
// read, as row security does; one with the function's key sees every row.
global.fetch = async (url, options) => {
	calls.push({url, options});
	const parsed = new URL(url), parts = parsed.pathname.split('/');
	if (parsed.hostname === 'www.googleapis.com') {
		let items;
		if (parts.at(-1) === 'channels') items = parsed.searchParams.get('id').split(',').includes('UC-watched')
			? [{id: 'UC-watched', snippet: {title: 'Watched channel'}, contentDetails: {relatedPlaylists: {uploads: 'watched-uploads'}}}] : [];
		if (parts.at(-1) === 'playlistItems') items = [{contentDetails: {videoId: 'newwatch001'}}];
		if (parts.at(-1) === 'videos') items = [{id: 'newwatch001', snippet: {title: 'New upload',
			channelId: 'UC-watched', channelTitle: 'Watched channel', publishedAt: '2026-12-11T00:00:00Z', categoryId: '27'}}];
		return {ok: true, json: async () => ({items})};
	}
	const table = parts[parts.indexOf('tables') + 1], id = parts[parts.indexOf('rows') + 1];
	const jwt = options.headers['X-Appwrite-JWT'];
	if (jwt && rejected) return response(401, {message: 'Invalid token'});
	const records = rows(table);
	if (options.method === 'GET') {
		let matches = jwt ? records.filter(row => row.$permissions?.includes(`read("user:${jwt}")`)) : records;
		const queries = [...parsed.searchParams.values()].map(value => JSON.parse(value));
		for (const query of queries) {
			if (query.method === 'equal') matches = matches.filter(row => query.values.includes(row[query.attribute]));
			if (query.method === 'lessThan') matches = matches.filter(row => row[query.attribute] < query.values[0]);
		}
		for (const query of queries) {
			if (query.method === 'cursorAfter') matches = matches.slice(matches.findIndex(row => row.$id === query.values[0]) + 1);
		}
		for (const query of queries)
			if (query.method === 'limit') matches = matches.slice(0, query.values[0]);
		return response(200, {rows: matches});
	}
	assert.ok(table.startsWith('catalog-') && !jwt, 'the function writes only the shared catalog, with its own key');
	if (options.method === 'POST') {
		const body = JSON.parse(options.body);
		if (records.some(row => row.$id === body.rowId)) return response(409, {});
		const row = {$id: body.rowId, ...body.data, $permissions: body.permissions};
		records.push(row);
		return response(201, row);
	}
	const index = records.findIndex(row => row.$id === id);
	if (index < 0) return response(404, {});
	if (options.method === 'DELETE') { records.splice(index, 1); return response(204, null); }
	Object.assign(records[index], JSON.parse(options.body).data);
	return response(200, records[index]);
};
const res = {json: (data, status = 200) => ({data, status})};
// The fixture's JWT is its user's ID.
const invoke = (user = 'alice') => run({req: {headers: {'x-appwrite-user-jwt': user, 'x-appwrite-key': 'key'}, bodyJson: {}}, res});
const own = (user, row) => ({...row, $permissions: [`read("user:${user}")`, `update("user:${user}")`, `delete("user:${user}")`]});

assert.equal((await run({req: {headers: {}, bodyJson: {}}, res})).status, 401);
rejected = true;
assert.equal((await invoke()).status, 401, 'a JWT Appwrite refuses is not a caller');
rejected = false;

rows('catalog-videos').push(...Array.from({length: 1000}, (_, index) => ({
	$id: 'v' + String(index).padStart(11, '0'), channelId: 'imported-' + Math.floor(index / 10),
	title: 'Imported video', category: 'Education', publishedAt: '2026-12-01T00:00:00Z',
})));
rows('catalog-channels').push({$id: 'imported-99', title: 'Imported channel', refreshedAt: new Date().toISOString()});
rows('preferences').push(own('alice', {$id: 'alice-preferences', historyEnabled: false, interests: []}));
rows('video-ratings').push(own('alice', {$id: 'alice-like', videoId: '00000000990', rating: 'like'}));
rows('video-ratings').push(own('bob', {$id: 'bob-like', videoId: '00000000000', rating: 'like'}));
rows('video-dismissals').push(own('alice', {$id: 'alice-dismissal', videoId: '00000000991'}));
rows('watch-events').push(own('alice', {$id: 'alice-watched', videoId: 'oldwatch001', channelId: 'UC-watched',
	visitedAt: new Date().toISOString()}));
let before = calls.length;
let recommended = await invoke();
assert.equal(recommended.status, 200);
assert.equal(recommended.data.videos.length, 24);
assert.equal(recommended.data.videos[0].channelId, 'imported-99', 'ranking uses the caller’s likes across all database pages');
assert.equal(recommended.data.videos[0].channel, 'Imported channel', 'channel titles are joined from catalog-channels');
assert.ok(!recommended.data.videos.some(row => row.id === '00000000991'), 'a dismissed video is not recommended');
assert.ok(!calls.slice(before).some(call => call.url.includes('/watch-events/rows?')),
	'disabled history is not even read for recommendations');
assert.equal((await invoke('bob')).data.videos[0].channelId, 'imported-0', 'each caller is ranked with their own rows');

rows('preferences')[0].historyEnabled = true;
for (let index = 0; index < 20; index++) {
	rows('subscriptions').push(own('alice', {$id: 'alice-sub-' + index, channelId: 'followed-' + index}));
	rows('catalog-channels').push({$id: 'followed-' + index, refreshedAt: new Date().toISOString()});
}
assert.ok((await invoke()).data.videos.some(row => row.id === 'newwatch001'),
	'a long subscription list does not prevent discovery of a watched channel’s new upload');
for (const call of calls.filter(call => call.url.includes('/rows') && !call.url.includes('/tables/catalog-'))) {
	assert.equal(call.options.method, 'GET', 'private rows are only read');
	assert.ok(call.options.headers['X-Appwrite-JWT'] && !call.options.headers['X-Appwrite-Key'],
		'every private read is made as the caller, never with the function’s key');
}
console.log('Recommendation ownership, ranking and history-consent regressions passed.');

// Exercise deletion entirely against an in-memory service.
{
	const removed = [];
	let refused = true, linkExists = false;
	global.fetch = async (url, options) => {
		const path = new URL(url).pathname;
		if (path === '/v1/users/alice') {
			assert.equal(options.headers['X-Appwrite-Key'], 'server');
			assert.equal(options.method, 'DELETE');
			removed.push(path);
			return {ok: true};
		}
		if (path.includes('/tables/apple-links/rows')) {
			assert.equal(options.headers['X-Appwrite-Key'], 'server');
			assert.equal(options.headers['X-Appwrite-JWT'], undefined);
			if (!linkExists) return response(200, {rows: []});
			if (options.method === 'GET') return response(200, {rows: [
				{$id: 'old', userCreatedAt: 'first'},
				{$id: 'link', userCreatedAt: 'second'},
			]});
			assert(path.endsWith('/link'));
			removed.push(path);
			return response(204, null);
		}
		assert.equal(options.headers['X-Appwrite-JWT'], 'client');
		assert.equal(options.headers['X-Appwrite-Key'], undefined);
		if (path === '/v1/account') return {ok: true, json: async () => ({$id: 'alice', $createdAt: 'second'})};
		if (options.method === 'GET') return response(200, {rows: [
			{$id: 'mine', $permissions: ['delete("user:alice")']},
			{$id: 'other', $permissions: ['delete("user:bob")']},
		]});
		assert(path.endsWith('/mine'));
		if (refused) return response(500, {});
		removed.push(path);
		return response(204, null);
	};
	const headers = {'x-appwrite-user-id': 'alice', 'x-appwrite-user-jwt': 'client', 'x-appwrite-key': 'server'};
	const invoke = (confirm, auth = headers) => run({req: {method: 'POST', headers: auth,
		bodyJson: {action: 'deleteAccount', confirm}}, res: {json: (_, status = 200) => status}});
	assert.equal(await invoke('alice', {}), 401);
	assert.equal(await invoke('bob'), 403);
	assert.equal(await invoke('alice'), 502);
	assert.equal(removed.length, 0);
	refused = false;
	assert.equal(await invoke('alice'), 200);
	assert.equal(removed.length, 9);
	assert.equal(removed.at(-1), '/v1/users/alice');
	linkExists = true;
	assert.equal(await invoke('alice'), 200);
	assert.equal(removed.at(-2), '/v1/tablesdb/video-browser/tables/apple-links/rows/link');
	assert.equal(removed.at(-1), '/v1/users/alice');
}
