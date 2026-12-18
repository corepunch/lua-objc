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
		const queries = [...parsed.searchParams.entries()].filter(([name]) => name.startsWith('queries[')).map(([, value]) => JSON.parse(value));
		for (const query of queries) {
			if (query.method === 'equal') matches = matches.filter(row => query.values.includes(row[query.attribute]));
			if (query.method === 'lessThan') matches = matches.filter(row => row[query.attribute] < query.values[0]);
			if (query.method === 'greaterThan') matches = matches.filter(row => row[query.attribute] > query.values[0]);
		}
		const orders = queries.filter(query => query.method.startsWith('order'));
		if (orders.length) matches = [...matches].sort((a, b) => {
			for (const {method, attribute} of orders) {
				const compared = a[attribute].localeCompare(b[attribute]);
				if (compared) return method === 'orderDesc' ? -compared : compared;
			}
			return 0;
		});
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
rows('catalog-videos').push({$id: 'vnewwatch001', title: 'New upload',
	channelId: 'UC-watched', category: 'Education', publishedAt: '2026-12-11T00:00:00Z'});
before = calls.length;
assert.ok((await invoke()).data.videos.some(row => row.id === 'newwatch001'),
	'a cached video from a consented-history channel is discovered');
assert.ok(calls.slice(before).every(call => !call.url.includes('googleapis.com') && call.options.method === 'GET'),
	'private preferences never trigger shared ingestion or a write');
for (const call of calls.filter(call => call.url.includes('/rows') && !call.url.includes('/tables/catalog-'))) {
	assert.equal(call.options.method, 'GET', 'private rows are only read');
	assert.ok(call.options.headers['X-Appwrite-JWT'] && !call.options.headers['X-Appwrite-Key'],
		'every private read is made as the caller, never with the function’s key');
}
console.log('Recommendation ownership, ranking and history-consent regressions passed.');

const maintain = (await import('./refresh.js')).default;
delete process.env.VIDEOBROWSER_CATALOG_MODE;
before = calls.length;
assert.ok((await maintain({req: {headers: {'x-appwrite-key': 'key'}}, res})).data.skipped);
assert.equal(calls.length, before, 'a new deployment cannot prune a scaled catalog by default');

const {indexedRecommendations} = await import('./candidates.js');
const {recommendations: oracle} = await import('./recommendations.js');
const privateProfile = (options = {}) =>
	({subscriptions: [], ratings: [], dismissals: [], preferences: [], history: [], ...options});
function indexedFixture(records) {
	const stats = {calls: 0, rows: 0};
	return {stats, equal: (attribute, values) => ({method: 'equal', attribute, values}),
		page: async (table, queries, {limit, cursor}) => {
			assert.equal(table, 'catalog-videos');
			assert.ok(limit <= 48);
			stats.calls++;
			let sorted = records;
			for (const {method, attribute, values} of queries) {
				if (method === 'equal') sorted = sorted.filter(row => values.includes(row[attribute]));
			}
			// Binary order deliberately differs from the ranker's localeCompare.
			if (queries.some(query => query.method === 'orderDesc'))
				sorted = [...sorted].sort((a, b) => b.publishedAt.localeCompare(a.publishedAt)
					|| (a.$id < b.$id ? -1 : a.$id === b.$id ? 0 : 1));
			const start = cursor ? sorted.findIndex(row => row.$id === cursor) + 1 : 0;
			const result = sorted.slice(start, start + limit);
			stats.rows += result.length;
			return result;
		}};
}
const item = (id, ch, date, category = 'Music') =>
	({$id: 'v' + id, videoId: id, title: 'Video', channelId: ch, publishedAt: date, category});
const utc = day => new Date(Date.UTC(2026, 11, 1) - day * 86400000).toISOString();
const id = number => String(number).padStart(11, '0');
for (const length of [10000, 100000]) {
	const videos = Array.from({length}, (_, index) => item(id(index), 'c' + index % 20, utc(index)));
	const db = indexedFixture(videos), profile = privateProfile();
	assert.deepEqual(await indexedRecommendations(db, profile), oracle(videos, profile));
	assert.deepEqual(db.stats, {calls: 1, rows: 48}, 'future catalog size does not increase default reads');
}
const duplicate = Array.from({length: 24}, (_, ii) => item(id(ii), 'one', utc(0)));
const other = Array.from({length: 32}, (_, ii) => item(id(ii + 24), 'c' + ii % 8, utc(1)));
const excluded = privateProfile({dismissals: duplicate.slice(0, 22).map(({videoId}) => ({videoId}))});
const diverse = indexedFixture([...duplicate, ...other]);
assert.equal(oracle(duplicate, excluded).length, 2, 'prefetching top 24 alone fails');
assert.deepEqual(await indexedRecommendations(diverse, excluded), oracle([...duplicate, ...other], excluded));
assert.ok(diverse.stats.calls > 1, 'exclusions and diversity are applied before early stop');

const mixedIds = ['ZZZZZZZZZZZ', 'AAAAAAAAAAA', 'aaaaaaaaaaa', '___________', '-----------'];
const tiedRows = [...Array.from({length: 47}, (_, ii) => item(id(ii), 't' + ii, utc(0))),
	...mixedIds.map((value, ii) => item(value, 'mixed' + ii, utc(0)))];
assert.deepEqual(await indexedRecommendations(indexedFixture(tiedRows), privateProfile()), oracle(tiedRows, privateProfile()),
	'date ties straddling a cursor page preserve existing ID collation');
const historyOnly = item('historical1', 'liked', utc(500), 'News');
const recent = item('recentvid11', 'liked', utc(10), 'News');
const preferred = item('preferred01', 'interesting', utc(1), 'Education');
const personal = privateProfile({ratings: [{videoId: historyOnly.videoId, rating: 'like'}],
	preferences: [{interests: ['Education'], historyEnabled: false}]});
const lookup = indexedFixture([historyOnly, recent, preferred]);
assert.deepEqual(await indexedRecommendations(lookup, personal), oracle([historyOnly, recent, preferred], personal));
assert.equal((await indexedRecommendations(lookup, personal))[0].id, recent.videoId,
	'old liked-video lookups independently establish channel priority');
const allOne = Array.from({length: 10000}, (_, ii) => item(id(ii), 'single-channel', utc(ii)));
const hardLimit = indexedFixture(allOne);
assert.equal((await indexedRecommendations(hardLimit, privateProfile())).length, 3);
assert.deepEqual(hardLimit.stats, {calls: 8, rows: 384}, 'a low-diversity catalog cannot exceed fallback budget');
console.log('Indexed catalog regressions: parity, page-boundary ties, exclusions, read budgets and 100K rows passed.');

const fanout = Array.from({length: 97}, (_, index) =>
	item(id(index), 'subscription-' + String(index).padStart(3, '0'), utc(98 - index)));
const fanoutProfile = privateProfile({subscriptions: fanout.map(({channelId}) => ({channelId}))});
const fanoutDB = indexedFixture(fanout);
assert.deepEqual(await indexedRecommendations(fanoutDB, fanoutProfile), oracle(fanout, fanoutProfile));
assert.equal((await indexedRecommendations(indexedFixture(fanout), fanoutProfile))[0].id, id(96),
	'the 97th subscription is no longer silently dropped by first-wave fan-out');
assert.equal(fanoutDB.stats.calls, 5, '97 channels fit in five bounded candidate queries');
assert.deepEqual(await indexedRecommendations(indexedFixture(fanout),
	privateProfile({subscriptions: [...fanoutProfile.subscriptions].reverse()})),
	oracle(fanout, fanoutProfile), 'account row order does not determine the sampled channels');

const uncatalogued = privateProfile({subscriptions: [{channelId: 'not-in-catalog'}]});
const notFoundDB = indexedFixture([preferred, recent]);
assert.deepEqual(await indexedRecommendations(notFoundDB, uncatalogued),
	oracle([preferred, recent], uncatalogued), 'uncatalogued subscriptions use stored generic fallback only');
assert.equal(notFoundDB.stats.calls, 2, 'missing subscription data does not trigger an ingestion sweep');

const {pilotRetention} = await import('./retention.js');
const now = Date.parse('2026-12-18T07:00:00Z');
const exp = days => new Date(now + days * 86400000).toISOString();
const valid = {verifiedAt: exp(-1), expiresAt: exp(28)};
const gate = pilotRetention(now);
for (const invalid of [{}, {verifiedAt: 'garbage', expiresAt: exp(1)}, {verifiedAt: exp(1), expiresAt: exp(2)},
	{verifiedAt: exp(-1), expiresAt: exp(0)}, {verifiedAt: exp(-1), expiresAt: exp(28.001)}])
	assert.equal(gate.accept(invalid), false);
assert.equal(gate.accept(valid), true);
assert.equal(gate.accept({verifiedAt: exp(0), expiresAt: exp(29)}), true);
const expiredLiked = {...item('expiredlike', 'no-expired-boost', utc(100)), verifiedAt: exp(-29), expiresAt: exp(0)};
const onceLiked = {...item('updatedclip', 'no-expired-boost', utc(1)), ...valid};
const current = {...item('currentclip', 'current', utc(2), 'Education'), ...valid};
const expiredTop = {...item('expiredtop1', 'current', utc(0), 'Education'), verifiedAt: exp(-30), expiresAt: exp(-1)};
const retentionProfile = privateProfile({ratings: [{videoId: expiredLiked.videoId, rating: 'like'}],
	preferences: [{interests: ['Education'], historyEnabled: false}]});
const retentionDB = indexedFixture([expiredLiked, onceLiked, current, expiredTop]);
const gatedQueries = [];
const originalPage = retentionDB.page;
retentionDB.page = (table, queries, page) => {
	gatedQueries.push(queries);
	// The mock intentionally does not enforce this predicate; defense in depth
	// at the caller must still exclude expired rows from serving and ranking.
	return originalPage(table, queries, page);
};
assert.deepEqual((await indexedRecommendations(retentionDB, retentionProfile, gate)).map(video => video.id),
	[current.videoId, onceLiked.videoId]);
assert.ok(gatedQueries.every(queries => queries.some(query =>
	query.method === 'greaterThan' && query.attribute === 'expiresAt')),
	'every page, including liked-ID lookups, asks the database to exclude expired rows');

const savedProject = process.env.APPWRITE_FUNCTION_PROJECT_ID;
process.env.VIDEOBROWSER_CATALOG_MODE = 'pilot';
delete process.env.VIDEOBROWSER_PILOT_PROJECT_ID;
assert.equal((await invoke()).status, 502, 'pilot must explicitly target a staging project');
process.env.APPWRITE_FUNCTION_PROJECT_ID = '6b1aac3600236f2fda21';
process.env.VIDEOBROWSER_PILOT_PROJECT_ID = process.env.APPWRITE_FUNCTION_PROJECT_ID;
assert.equal((await invoke()).status, 502, 'pilot refuses the production project even if configured');
process.env.APPWRITE_FUNCTION_PROJECT_ID = savedProject;
process.env.VIDEOBROWSER_PILOT_PROJECT_ID = savedProject;
const fresh = {verifiedAt: new Date(Date.now() - 60000).toISOString(),
	expiresAt: new Date(Date.now() + 86400000).toISOString()};
rows('catalog-videos').push({$id: 'vpilotvideo1', title: 'Pilot title', channelId: 'pilot', category: 'Education',
	publishedAt: utc(0), ...fresh});
rows('catalog-channels').push({$id: 'pilot', title: 'Unverified channel title'});
let gated = await invoke('bob');
assert.equal(gated.status, 200);
assert.deepEqual(gated.data.videos.map(row => row.id), ['pilotvideo1'], 'pilot never falls back to trial rows');
assert.equal(gated.data.videos[0].channel, undefined, 'an unverified channel title is not served');
Object.assign(rows('catalog-channels').find(row => row.$id === 'pilot'), fresh);
gated = await invoke('bob');
assert.equal(gated.data.videos[0].channel, 'Unverified channel title', 'fresh verified channel title can be joined');
delete process.env.VIDEOBROWSER_CATALOG_MODE;
delete process.env.VIDEOBROWSER_PILOT_PROJECT_ID;
console.log('Pilot retention, 97-channel fan-out, and uncatalogued-channel fallback regressions passed.');
