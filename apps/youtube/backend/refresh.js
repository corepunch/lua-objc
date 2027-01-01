import {BackendError, storage} from './storage.js';
import {pruneAppleChallenges} from './apple-sign-in.js';
import {maintain} from './catalog.js';

export default async ({req, res, error: report = console.error}) => {
	const key = req.headers['x-appwrite-key'];
	if (!key) return res.json({error: 'Server authentication required.'}, 401);
	try {
		const store = storage({'X-Appwrite-Key': key});
		const result = await maintain(store, Date.now(), report);
		try { await pruneAppleChallenges(store); }
		catch { report('Could not remove expired Apple sign-in challenges.'); }
		return res.json({ok: true, channels: result.channels, videos: result.videos});
	} catch (error) {
		if (!(error instanceof BackendError)) throw error;
		report(error.message);
		return res.json({error: error.message}, 502);
	}
};
