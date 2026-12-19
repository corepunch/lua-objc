import {storage} from './storage.js';

// Only the final account removal needs users.write. All row operations use the caller's
// session so the function key never grants access to anyone's library.
const tables = ['playlist-items', 'playlists', 'subscription-groups', 'subscriptions',
	'video-ratings', 'video-dismissals', 'watch-events', 'preferences'];

export default async ({req, res}) => {
	const jwt = req.headers['x-appwrite-user-jwt'], key = req.headers['x-appwrite-key'];
	const endpoint = process.env.APPWRITE_FUNCTION_API_ENDPOINT;
	const project = {'X-Appwrite-Project': process.env.APPWRITE_FUNCTION_PROJECT_ID};
	if (!jwt || !key) return res.json({error: 'Sign in again before deleting your account.'}, 401);
	if (req.method !== 'POST')
		return res.json({error: 'Confirmation required.'}, 400);
	try {
		const auth = {'X-Appwrite-JWT': jwt};
		const account = await fetch(endpoint + '/account', {headers: {...project, ...auth}});
		const id = account.ok && (await account.json()).$id;
		// Account identity comes from Appwrite. A stale confirmation from a
		// different session must never select the account to remove.
		if (!id || id !== req.bodyJson.confirm || id !== req.headers['x-appwrite-user-id'])
			return res.json({error: 'Account changed. Please try again.'}, 403);
		const own = storage(auth);
		for (const table of tables) {
			const rows = await own.list(table);
			const owned = rows.filter(row => row.$permissions?.includes('delete("user:' + id + '")'));
			for (let i = 0; i < owned.length; i += 6)
				await Promise.all(owned.slice(i, i + 6).map(row => own.remove(table, row.$id)));
		}
		const result = await fetch(endpoint + '/users/' + encodeURIComponent(id),
			{method: 'DELETE', headers: {...project, 'X-Appwrite-Key': key}});
		if (result.ok) return res.json({deleted: true});
	} catch {
		// Keep the account available for another attempt after a partial failure.
	}
	return res.json({error: 'Deletion could not finish. Please retry.'}, 502);
};
