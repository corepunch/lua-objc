const endpoint = process.env.APPWRITE_FUNCTION_API_ENDPOINT;
const project = process.env.APPWRITE_FUNCTION_PROJECT_ID;
const base = '/tablesdb/video-browser/tables/';

export default async ({req, res}) => {
	const jwt = req.headers['x-appwrite-user-jwt'];
	const key = req.headers['x-appwrite-key'];
	if (!jwt || !key) return res.json({error: 'Authentication required.'}, 401);
	const identity = await fetch(endpoint + '/account', {headers: {'X-Appwrite-Project': project, 'X-Appwrite-JWT': jwt}});
	if (!identity.ok) return res.json({error: 'Authentication required.'}, 401);
	const userId = (await identity.json()).$id;
	if (!userId) return res.json({error: 'Authentication required.'}, 401);
	let input;
	try { input = req.bodyJson ?? JSON.parse(req.bodyText || '{}'); } catch { return res.json({error: 'Invalid request.'}, 400); }
	const subscription = input.kind === 'subscription';
	const rating = input.kind === 'rating';
	const field = subscription ? 'channelId' : 'videoId';
	const table = subscription ? 'subscriptions' : 'video-ratings';
	const id = input.id;
	if ((!subscription && !rating) || typeof id !== 'string' ||
		(subscription ? !/^[\w-]{1,128}$/.test(id) : !/^[\w-]{11}$/.test(id)) ||
		(subscription ? ![true, false].includes(input.value) : !['like', 'dislike', null].includes(input.value)))
		return res.json({error: 'Invalid request.'}, 400);
	const headers = {'X-Appwrite-Project': project, 'X-Appwrite-Key': key, 'Content-Type': 'application/json'};
	async function call(method, path, body) {
		const response = await fetch(endpoint + path, {method, headers, body: body && JSON.stringify(body)});
		const text = await response.text();
		return {status: response.status, data: text ? JSON.parse(text) : null};
	}
	const queries = new URLSearchParams();
	queries.append('queries[0]', JSON.stringify({method: 'equal', attribute: 'userId', values: [userId]}));
	queries.append('queries[1]', JSON.stringify({method: 'equal', attribute: field, values: [id]}));
	const path = base + table + '/rows';
	const existing = await call('GET', path + '?' + queries);
	if (existing.status !== 200) return res.json({error: 'Could not load the record.'}, 502);
	const row = existing.data.rows[0];
	const remove = subscription ? !input.value : input.value === null;
	if (remove && !row) return res.json({ok: true});
	if (remove) {
		const answer = await call('DELETE', path + '/' + row.$id);
		return answer.status < 300 || answer.status === 404 ? res.json({ok: true}) : res.json({error: 'Could not remove the record.'}, 502);
	}
	if (row && subscription) return res.json({ok: true});
	if (row) {
		const answer = await call('PATCH', path + '/' + row.$id, {data: {rating: input.value}});
		return answer.status < 300 ? res.json({ok: true}) : res.json({error: 'Could not update the rating.'}, 502);
	}
	const data = {userId, [field]: id};
	if (rating) data.rating = input.value;
	const answer = await call('POST', path, {rowId: 'unique()', data, permissions: [`read("user:${userId}")`]});
	if (answer.status === 409) return res.json({error: 'The record changed. Please retry.'}, 409);
	return answer.status < 300 ? res.json({ok: true}) : res.json({error: 'Could not save the record.'}, 502);
};
