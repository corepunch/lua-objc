import {BackendError, storage} from './storage.js';
import {catalog} from './catalog.js';

export default async ({req, res, error: report = console.error}) => {
	const key = req.headers['x-appwrite-key'];
	if (!key) return res.json({error: 'Server authentication required.'}, 401);
	try {
		const result = await catalog(storage(key));
		return res.json({ok: true, channels: result.channels.length, videos: result.videos.length});
	} catch (error) {
		if (!(error instanceof BackendError)) throw error;
		report(error.message);
		return res.json({error: error.message}, 502);
	}
};
