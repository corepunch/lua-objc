import {BackendError, storage} from './storage.js';
import {titles, videos} from './catalog.js';
import {recommendations} from './recommendations.js';

import appleSignIn from './apple-sign-in.js';
import deleteAccount from './delete-account.js';

// For You. YouTube's API has no
// recommendations, so this ranks the shared catalog for the caller.
//
// Everything a person saves is written by the app itself, as rows only
// that person can read (the app's remote models). They are read here with
// the caller's own JWT: Appwrite's row security answers exactly the
// caller's rows, so nothing here is told, or trusts, who the caller is.
// The catalog is shared and written with the function's key.
export default async ({req, res, error: report = console.error}) => {
	const jwt = req.headers['x-appwrite-user-jwt'], key = req.headers['x-appwrite-key'];
	if (!jwt || !key) return res.json({error: 'Authentication required.'}, 401);
	if (['appleChallenge', 'appleSignIn', 'appleLinkChallenge', 'appleLink'].includes(req.bodyJson?.action)) return appleSignIn({req, res});
	if (req.bodyJson?.action === 'deleteAccount') return deleteAccount({req, res});
	try {
		const own = storage({'X-Appwrite-JWT': jwt});
		const [subscriptions, ratings, dismissals, preferences] = await Promise.all(
			['subscriptions', 'video-ratings', 'video-dismissals', 'preferences'].map(table => own.list(table)));
		const history = preferences[0]?.historyEnabled ? await own.list('watch-events') : [];
		history.sort((a, b) => b.visitedAt.localeCompare(a.visitedAt));
		const watched = [...new Set(history.map(row => row.channelId))].slice(0, 8);
		const personal = [...new Set([...subscriptions.slice(0, 16 - watched.length).map(row => row.channelId), ...watched])];
		const catalog = storage({'X-Appwrite-Key': key});
		const ranked = recommendations(await videos(catalog, personal, Date.now(), report),
			{subscriptions, ratings, dismissals, preferences, history});
		const names = await titles(catalog, ranked.map(video => video.channelId));
		return res.json({ok: true, videos: ranked.map(video => ({...video, channel: names.get(video.channelId)}))});
	} catch (error) {
		if (!(error instanceof BackendError)) throw error;
		if (error.status === 401) return res.json({error: 'Authentication required.'}, 401);
		report(error.message);
		return res.json({error: error.message}, 502);
	}
};
