import assert from 'node:assert/strict';
import {createHash, generateKeyPairSync, sign} from 'node:crypto';
import run from './main.js';

process.env.APPWRITE_FUNCTION_API_ENDPOINT = 'https://appwrite.test/v1';
process.env.APPWRITE_FUNCTION_PROJECT_ID = 'project';
const {privateKey, publicKey} = generateKeyPairSync('rsa', {modulusLength: 2048});
const fixtureKey = {...publicKey.export({format: 'jwk'}), kid: 'test', alg: 'RS256', use: 'sig'};
const rows = new Map(), links = new Map(), users = new Map();
const account = {$id: 'registered', email: 'registered@example.test', emailVerification: false,
	$createdAt: '2026-02-01T00:00:00Z', labels: ['existing']};
users.set(account.$id, account);
let tokens = 0;
const response = (status, data) => ({status, ok: status < 300,
	text: async () => data ? JSON.stringify(data) : '', json: async () => data});

global.fetch = async (input, options) => {
	const url = new URL(input);
	if (url.hostname === 'appleid.apple.com') {
		assert.equal(url.pathname, '/auth/keys');
		return response(200, {keys: [fixtureKey]});
	}
	const method = options.method, body = options.body && JSON.parse(options.body);
	if (url.pathname.startsWith('/v1/account/sessions/')) {
		assert.equal(options.headers['X-Appwrite-Key'], undefined);
		const session = JSON.parse(Buffer.from(options.headers['X-Appwrite-JWT'].split('.')[1], 'base64url')).sessionId;
		assert.equal(url.pathname, '/v1/account/sessions/' + session);
		return response(200, {$id: session, userId: session === 'registered-email-session' ? account.$id : session,
			provider: session === 'registered-email-session' ? 'email' : 'anonymous'});
	}
	if (url.pathname === '/v1/account') {
		assert.equal(options.headers['X-Appwrite-Key'], undefined);
		const session = JSON.parse(Buffer.from(options.headers['X-Appwrite-JWT'].split('.')[1], 'base64url')).sessionId;
		return response(200, users.get(session === 'registered-email-session' ? account.$id : session) ||
			{$id: session, email: ''});
	}
	assert.equal(options.headers['X-Appwrite-Key'], 'key');
	const parts = url.pathname.slice(4).split('/');
	if (parts[0] === 'tablesdb') {
		if (parts[3] === 'apple-links') {
			if (method === 'POST') {
				assert.deepEqual(body.permissions, []);
				if (links.has(body.rowId) || [...links.values()].some(link => link.userId === body.data.userId))
					return response(409);
				links.set(body.rowId, body.data);
				return response(201);
			}
			return links.has(parts[5]) ? response(200, links.get(parts[5])) : response(404);
		}
		assert.equal(parts[3], 'apple-sign-in-challenges');
		if (method === 'POST') {
			assert.deepEqual(body.permissions, []);
			if (rows.has(body.rowId)) return response(409);
			rows.set(body.rowId, {...body.data, $createdAt: new Date().toISOString()});
			return response(201);
		}
		return rows.has(parts[5]) ? response(200, rows.get(parts[5])) : response(404);
	}
	assert.equal(parts[0], 'users');
	if (!parts[1]) {
		if ([...users.values()].some(user => user.email.toLowerCase() === body.email.toLowerCase())) return response(409);
		const user = {$id: body.userId, email: body.email};
		users.set(user.$id, user);
		return response(201, user);
	}
	const user = users.get(parts[1]);
	if (!user) return response(404);
	if (parts[2] === 'tokens') {
		assert.equal(user.emailVerification, user.$id !== account.$id);
		assert.deepEqual(body, {length: 32, expire: 120});
		return response(201, {$id: 'token' + ++tokens, secret: 'example'});
	}
	if (parts[2] === 'labels') user.labels = body.labels;
	if (parts[2] === 'prefs') user.prefs = body.prefs;
	if (parts[2] === 'verification') user.emailVerification = body.emailVerification;
	return response(200, user);
};

const request = (sessionId, bodyJson) => run({
	req: {method: 'POST', headers: {'x-appwrite-user-jwt': 'header.' + encode({sessionId}) + '.signature',
		'x-appwrite-key': 'key'}, bodyJson},
	res: {json: (data, status = 200) => ({data, status})},
});
const guest = 'guest-a';
const challenge = async (session = guest) => (await request(session, {action: 'appleChallenge'})).data.nonce;
const encode = data => Buffer.from(JSON.stringify(data)).toString('base64url');
function credential(nonce, override = {}) {
	const data = encode({alg: 'RS256', kid: 'test'}) + '.' + encode({
		iss: 'https://appleid.apple.com', aud: 'org.luaobjc.youtube-browser', sub: 'apple-subject',
		exp: Math.floor(Date.now() / 1000) + 60, nonce, email: 'apple@example.test', email_verified: 'true', ...override,
	});
	return data + '.' + sign('sha256', Buffer.from(data), privateKey).toString('base64url');
}
const exchange = (identityToken, session = guest, agreement = '2027-01-01') =>
	request(session, {action: 'appleSignIn', identityToken, agreement});

assert.equal((await request('registered-email-session', {action: 'appleChallenge'})).status, 403);
const nonce = await challenge();
const token = credential(nonce);
assert.equal((await exchange(token, guest, 'stale')).status, 400);
assert.equal((await exchange(token, 'other-guest')).status, 401);
assert.equal((await exchange(credential(nonce, {aud: 'other-app'}))).status, 401);
assert.equal((await exchange(credential(nonce, {exp: 0}))).status, 401);
assert.equal((await exchange(token.slice(0, token.lastIndexOf('.') + 1) + 'AAAA')).status, 401);
assert.equal(tokens, 0);

const outcomes = await Promise.all([exchange(token), exchange(token)]);
assert.deepEqual(outcomes.map(result => result.status).sort(), [200, 401]);
const {userId, tokenId, secret} = outcomes.find(result => result.status === 200).data;
assert.equal(tokenId, 'token1');
assert.equal(secret, 'example');
assert.equal((await exchange(token)).status, 401);
assert.equal(users.get(userId).email, 'apple@example.test');
assert.equal(users.get(userId).prefs.videoBrowserAgreement.version, '2027-01-01');
assert.equal((await exchange(credential(await challenge(), {email: undefined}))).data.userId, userId);

const squatted = 'apple.' + createHash('sha256').update('squatted').digest('hex').slice(0, 30);
users.set(squatted, {email: 'attacker@example.test'});
assert.equal((await exchange(credential(await challenge(), {sub: 'squatted'}))).status, 409);
assert.equal((await exchange(credential(await challenge(), {sub: 'new-subject'}))).status, 409);
assert.equal((await exchange(credential(await challenge(), {sub: 'new-subject', email_verified: false}))).status, 422);
const expired = await challenge();
rows.get(expired).$createdAt = '2026-01-01T00:00:00Z';
assert.equal((await exchange(credential(expired))).status, 401);
assert.equal(tokens, 2);

const linkChallenge = async () => (await request(account.$id, {action: 'appleLinkChallenge'})).data.nonce;
const link = (identityToken, session = account.$id) => request(session, {action: 'appleLink', identityToken});
const linkClaims = {sub: 'link-subject', email: account.email.toUpperCase()};
const unrelatedClaims = {sub: 'another-subject', email: account.email};
assert.equal((await request(guest, {action: 'appleLinkChallenge'})).status, 403);
assert.equal((await link(credential(await challenge(), linkClaims))).status, 401);
assert.equal((await link(credential(await linkChallenge()), guest)).status, 403);
assert.equal((await link(credential(await linkChallenge(), {email: account.email}))).status, 409);
assert.equal((await link(credential(await linkChallenge(), {sub: 'link-subject'}))).status, 422);
assert.equal((await link(credential(await linkChallenge(), {...linkClaims, email_verified: false}))).status, 422);
assert.equal((await exchange(credential(await challenge(), linkClaims))).status, 409);
assert.equal(links.size, 0, 'ordinary sign-in never creates links');
assert.equal((await request('registered-email-session', {action: 'appleLinkChallenge'})).status, 200);
const proof = credential(await linkChallenge(), linkClaims);
assert.deepEqual((await link(proof)).data, {ok: true, linked: true});
assert.deepEqual(account.labels, ['existing', 'appleLinked']);
assert.equal((await link(proof)).status, 401);
assert.equal((await link(credential(await linkChallenge(), unrelatedClaims))).status, 409);
assert.equal((await link(credential(await linkChallenge(), linkClaims))).status, 200);
assert.equal(tokens, 2, 'linking does not create sign-in tokens');
assert.equal((await exchange(credential(await challenge(), {sub: linkClaims.sub, email: undefined}))).data.userId, account.$id);
assert.equal((await exchange(credential(await challenge(), {email: undefined}))).data.userId, userId);
account.$createdAt = '2026-03-01T00:00:00Z';
assert.equal((await exchange(credential(await challenge(), linkClaims))).status, 409);
assert.equal(tokens, 4, 'a stale link never issues a token for a recreated account');
