import {BackendError, storage} from './storage.js';
import {maintain} from './catalog.js';

export default async ({req, res, error: report = console.error}) => {
	const key = req.headers['x-appwrite-key'];
	if (!key) return res.json({error: 'Server authentication required.'}, 401);
	// Do not run the prototype's full scans or destructive 1,000-row cap
	// on an indexed catalog. A source-specific retention worker must be
	// installed and verified before enabling that catalog for public use.
	if (process.env.VIDEOBROWSER_CATALOG_MODE !== 'trial')
		return res.json({ok: true, skipped: 'trial cleanup is off; configure source-specific retention before import'});
	try {
		const result = await maintain(storage({'X-Appwrite-Key': key}), Date.now(), report);
		return res.json({ok: true, channels: result.channels, videos: result.videos});
	} catch (error) {
		if (!(error instanceof BackendError)) throw error;
		report(error.message);
		return res.json({error: error.message}, 502);
	}
};
