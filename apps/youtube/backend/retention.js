import {BackendError} from './storage.js';

const MAX_AGE = 29 * 86400000;
const PRODUCTION = '6b1aac3600236f2fda21';

// Verification relates to fetched metadata, not the age of the source claim
// or the publication date. Keep the clock fixed for a single recommendation.
export function pilotRetention(now = Date.now()) {
	return {
		filters: [{method: 'greaterThan', attribute: 'expiresAt', values: [new Date(now).toISOString()]}],
		accept: ({verifiedAt, expiresAt}) => {
			if (typeof verifiedAt !== 'string' || typeof expiresAt !== 'string') return false;
			const verified = Date.parse(verifiedAt), expires = Date.parse(expiresAt);
			return verified <= now && now < expires && expires - verified <= MAX_AGE;
		},
	};
}

// The pilot is explicitly scoped to a disposable non-production project.
// A mistyped or mismatched project must fail closed instead of serving trial rows.
export function configuredRetention(now) {
	if (process.env.VIDEOBROWSER_CATALOG_MODE !== 'pilot') return undefined;
	const project = process.env.APPWRITE_FUNCTION_PROJECT_ID;
	if (!project || project === PRODUCTION || project !== process.env.VIDEOBROWSER_PILOT_PROJECT_ID)
		throw new BackendError('Catalog pilot requires its separate configured staging project.');
	return pilotRetention(now);
}
