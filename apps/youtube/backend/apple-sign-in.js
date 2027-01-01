import {createHash, createPublicKey, randomBytes, verify} from 'node:crypto';
import {storage} from './storage.js';

const issuer = 'https://appleid.apple.com';
const audience = 'org.luaobjc.youtube-browser';
const agreementVersion = '2027-01-01';
const challengeLifetime = 5 * 60 * 1000;
const table = '/tablesdb/video-browser/tables/apple-sign-in-challenges/rows';
const links = '/tablesdb/video-browser/tables/apple-links/rows';
const appleLabel = 'appleSignIn';
const linkedLabel = 'appleLinked';
let keys, keysExpireAt;

class SignInError extends Error {
	constructor(status, message) {
		super(message);
		this.status = status;
	}
}

function invalidCredential() {
	return new SignInError(401, 'Apple sign-in expired or could not be verified. Please try again.');
}

async function publicKey(kid) {
	if (!keys || Date.now() >= keysExpireAt) {
		const response = await fetch(issuer + '/auth/keys', {redirect: 'error', signal: AbortSignal.timeout(5000)});
		if (!response.ok) throw new Error('Could not fetch Apple signing keys.');
		const document = await response.json();
		if (!Array.isArray(document.keys)) throw new Error('Invalid Apple signing keys.');
		keys = document.keys;
		keysExpireAt = Date.now() + challengeLifetime;
	}
	const jwk = keys.find(key => key.kid === kid && key.kty === 'RSA' &&
		key.alg === 'RS256' && key.use === 'sig');
	if (!jwk) throw invalidCredential();
	return createPublicKey({key: jwk, format: 'jwk'});
}

async function identity(token) {
	if (typeof token !== 'string' || token.length > 8192) throw invalidCredential();
	const parts = token.split('.');
	if (parts.length !== 3 || parts.some(part => !/^[A-Za-z0-9_-]+$/.test(part)))
		throw invalidCredential();
	let header, claims;
	try {
		header = JSON.parse(Buffer.from(parts[0], 'base64url'));
		claims = JSON.parse(Buffer.from(parts[1], 'base64url'));
	} catch {
		throw invalidCredential();
	}
	if (header?.alg !== 'RS256' || typeof header.kid !== 'string' || header.crit !== undefined ||
		claims?.iss !== issuer || claims.aud !== audience ||
		!Number.isSafeInteger(claims.exp) || claims.exp <= Date.now() / 1000 ||
		typeof claims.sub !== 'string' || !claims.sub || claims.sub.length > 255 ||
		typeof claims.nonce !== 'string' || !/^[nl][A-Za-z0-9_-]{32}$/.test(claims.nonce))
		throw invalidCredential();
	if (!verify('sha256', Buffer.from(parts[0] + '.' + parts[1]), await publicKey(header.kid),
		Buffer.from(parts[2], 'base64url')))
		throw invalidCredential();
	return claims;
}

function expect(response, status) {
	if (response.status !== status) throw new Error('Unexpected Appwrite response.');
	return response.data;
}

async function consume(request, nonce, sessionId) {
	const row = await request('GET', table + '/' + nonce);
	if (row.status === 404) throw invalidCredential();
	const challenge = expect(row, 200);
	const createdAt = Date.parse(challenge.$createdAt);
	if (challenge.sessionId !== sessionId || !Number.isFinite(createdAt) ||
		Date.now() >= createdAt + challengeLifetime)
		throw invalidCredential();
	// A unique claim row makes replay protection atomic even when two
	// executions have both read the challenge.
	const claimed = await request('POST', table, {
		rowId: (nonce.startsWith('l') ? 'd' : 'c') + nonce.slice(1), data: {sessionId}, permissions: [],
	});
	if (claimed.status === 409) throw invalidCredential();
	expect(claimed, 201);
	if (Date.now() >= createdAt + challengeLifetime) throw invalidCredential();
}

function appleUserId(subject) {
	return 'apple.' + createHash('sha256').update(subject).digest('hex').slice(0, 30);
}

function verifiedEmail(claims) {
	const {email, email_verified: verified} = claims;
	if ((verified === true || verified === 'true') &&
		typeof email === 'string' && email.length <= 254 && /^[^\s@]+@[^\s@]+$/.test(email))
		return email;
}

async function linkAppleUser(request, claims, account) {
	const email = verifiedEmail(claims);
	if (!email || email.toLowerCase() !== account.email.toLowerCase())
		throw new SignInError(422, 'Use an Apple account that shares the email address on this account.');
	const rowId = appleUserId(claims.sub);
	const standalone = await request('GET', '/users/' + rowId);
	if (standalone.status !== 404) {
		expect(standalone, 200);
		throw new SignInError(409, 'This Apple account already has an account.');
	}
	const data = {userId: account.$id, userCreatedAt: account.$createdAt};
	const inserted = await request('POST', links, {rowId, data, permissions: []});
	if (inserted.status === 409) {
		const existing = await request('GET', links + '/' + rowId);
		if (existing.status !== 200 || existing.data.userId !== data.userId ||
			existing.data.userCreatedAt !== data.userCreatedAt)
			throw new SignInError(409, 'This Apple account or email account already has an Apple link.');
	} else {
		expect(inserted, 201);
	}
	const labels = account.labels || [];
	if (!labels.includes(linkedLabel))
		expect(await request('PUT', '/users/' + account.$id + '/labels', {labels: [...labels, linkedLabel]}), 200);
}

async function linkedAppleUser(request, appleId) {
	const result = await request('GET', links + '/' + appleId);
	if (result.status === 404) return null;
	const link = expect(result, 200);
	const path = '/users/' + encodeURIComponent(link.userId);
	const linked = await request('GET', path);
	if (linked.status === 404) throw new SignInError(409, 'This Apple account link is unavailable.');
	const user = expect(linked, 200);
	if (!link.userCreatedAt || user.$createdAt !== link.userCreatedAt || user.status === false)
		throw new SignInError(409, 'This Apple account link is unavailable.');
	// Preserve a standalone account if legacy creation overlapped linking.
	const standalone = await request('GET', '/users/' + appleId);
	if (standalone.status !== 404 && expect(standalone, 200).labels?.includes(appleLabel))
		return null;
	return {path, userId: user.$id};
}

async function appleUser(request, claims) {
	const userId = appleUserId(claims.sub);
	const linked = await linkedAppleUser(request, userId);
	if (linked) return linked;
	const path = '/users/' + userId;
	const email = verifiedEmail(claims);
	let result = await request('GET', path);
	if (result.status === 404) {
		if (!email) throw new SignInError(422, 'Apple did not provide a verified email address.');
		const created = await request('POST', '/users', {userId, email});
		if (created.status === 201) {
			// A user-selected ID can collide with this ID. Only a user created
			// by this function may be marked as an Apple account.
			expect(await request('PATCH', path + '/verification', {emailVerification: true}), 200);
			const labeled = await request('PUT', path + '/labels', {labels: [appleLabel]});
			result = {status: 200, data: expect(labeled, 200)};
		} else if (created.status === 409) {
			result = await request('GET', path);
			if (result.status === 404)
				throw new SignInError(409, 'An account already uses this email address.');
		} else {
			expect(created, 201);
		}
	}
	const user = expect(result, 200);
	if (!user.labels?.includes(appleLabel))
		throw new SignInError(409, 'Apple sign-in is unavailable for this account.');
	if (user.prefs?.videoBrowserAgreement?.version !== agreementVersion) {
		const prefs = {...user.prefs, videoBrowserAgreement: {
			version: agreementVersion, acceptedAt: new Date().toISOString(),
		}};
		expect(await request('PATCH', path + '/prefs', {prefs}), 200);
	}
	return {path, userId};
}

export async function pruneAppleChallenges(store) {
	const params = new URLSearchParams([
		['queries[0]', JSON.stringify({method: 'lessThan', attribute: '$createdAt',
			values: [new Date(Date.now() - challengeLifetime).toISOString()]})],
		['queries[1]', JSON.stringify({method: 'limit', values: [100]})],
	]);
	const rows = expect(await store.request('GET', table + '?' + params), 200).rows;
	for (let i = 0; i < rows.length; i += 6)
		await Promise.all(rows.slice(i, i + 6).map(row => store.remove('apple-sign-in-challenges', row.$id)));
}

export default async function appleSignIn({req, res}) {
	if (req.method !== 'POST') return res.json({error: 'A POST request is required.'}, 405);
	const {action, identityToken, agreement} = req.bodyJson;
	const linking = action === 'appleLinkChallenge' || action === 'appleLink';
	const sessionRequired = linking ? 'Sign in with email to link Apple.' : 'A guest session is required.';
	if (action === 'appleSignIn' && agreement !== agreementVersion)
		return res.json({error: 'Accept the current agreement to continue.'}, 400);
	try {
		const jwt = req.headers['x-appwrite-user-jwt'];
		let sessionId;
		try {
			sessionId = JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url')).sessionId;
		} catch {
			throw new SignInError(401, sessionRequired);
		}
		if (typeof sessionId !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,35}$/.test(sessionId) ||
			sessionId === 'current')
			throw new SignInError(401, sessionRequired);
		// Appwrite verifies this JWT before returning the selected session.
		const auth = storage({'X-Appwrite-JWT': jwt});
		const session = await auth.request('GET', '/account/sessions/' + sessionId);
		if (session.status === 401 || session.status === 404)
			throw new SignInError(401, sessionRequired);
		const caller = expect(session, 200);
		if (caller.$id !== sessionId || (!linking && caller.provider !== 'anonymous'))
			throw new SignInError(403, sessionRequired);
		let account;
		if (linking) {
			const result = await auth.request('GET', '/account');
			if (result.status === 401) throw new SignInError(401, sessionRequired);
			account = expect(result, 200);
			if (!account.email || !account.$createdAt ||
				!account.$id || account.$id !== caller.userId || account.labels?.includes(appleLabel))
				throw new SignInError(403, sessionRequired);
		}
		const {request} = storage({'X-Appwrite-Key': req.headers['x-appwrite-key']});
		const prefix = linking ? 'l' : 'n';
		if (action === 'appleChallenge' || action === 'appleLinkChallenge') {
			const nonce = prefix + randomBytes(24).toString('base64url');
			expect(await request('POST', table, {rowId: nonce, data: {sessionId}, permissions: []}), 201);
			return res.json({ok: true, nonce});
		}
		const claims = await identity(identityToken);
		if (!claims.nonce.startsWith(prefix)) throw invalidCredential();
		await consume(request, claims.nonce, sessionId);
		if (linking) {
			await linkAppleUser(request, claims, account);
			return res.json({ok: true, linked: true});
		}
		const {path, userId} = await appleUser(request, claims);
		const token = expect(await request('POST', path + '/tokens', {length: 32, expire: 120}), 201);
		if (typeof token.secret !== 'string' || !token.secret) throw new Error('Missing Appwrite login secret.');
		return res.json({ok: true, userId, tokenId: token.$id, secret: token.secret});
	} catch (error) {
		if (error instanceof SignInError) return res.json({error: error.message}, error.status);
		return res.json({error: 'Apple sign-in could not finish. Please try again.'}, 502);
	}
}
