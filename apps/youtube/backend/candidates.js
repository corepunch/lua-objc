import {recommendations} from './recommendations.js';

const TABLE = 'catalog-videos';
const PAGE = 48;
const GROUP = 24;
const PAGES_PER_BUCKET = 8;
const LIKE_BATCHES = 4;
const LIKE_BATCH = 32;
const MAX_RESULTS = 24;
const ORDER = [{method: 'orderDesc', attribute: 'publishedAt'}, {method: 'orderAsc', attribute: '$id'}];
const unique = values => [...new Set(values.filter(Boolean))];
const split = (values, size, groups) => Array.from({length: Math.min(groups, Math.ceil(values.length / size))},
	(_, index) => values.slice(index * size, (index + 1) * size));
const fromRow = ({$id, title, channelId, category, publishedAt}) =>
	({videoId: $id.slice(1), title, channelId, category, publishedAt});

// Likes often point at old videos outside any candidate page. Resolve only
// the caller's liked IDs, independently from the per-priority candidate search.
async function likedChannels(db, ratings, retention) {
	const ids = unique(ratings.filter(({rating, videoId}) => rating === 'like' && typeof videoId === 'string'
		&& /^[a-zA-Z0-9_-]{11}$/.test(videoId)).map(row => 'v' + row.videoId));
	const batches = await Promise.all(split(ids, LIKE_BATCH, LIKE_BATCHES)
		.map(batch => db.page(TABLE, [db.equal('$id', batch), ...(retention?.filters ?? [])], {limit: batch.length})));
	return unique(batches.flat().filter(row => !retention || retention.accept(row)).map(row => row.channelId));
}

// High-to-low priority using indexed recency queries. Stop only once the
// ranker has a full eligible result and every active stream is past its
// cutoff date; the entire boundary tie is read when it fits the budget.
// DB tie order need not match localeCompare: the ranker orders collected ties.
// When the hard budget wins, return the best available sample, never scan.
export async function indexedRecommendations(db, profile, retention) {
	const likes = await likedChannels(db, profile.ratings, retention);
	const preferences = profile.preferences[0];
	const buckets = [
		['channelId', unique(profile.subscriptions.map(row => row.channelId)).sort()],
		['channelId', likes],
		['category', unique(preferences?.interests || [])],
		['channelId', preferences?.historyEnabled ? unique([...profile.history]
			.sort((a, b) => (b.visitedAt || '').localeCompare(a.visitedAt || '')
				|| a.channelId.localeCompare(b.channelId)).map(row => row.channelId)) : []],
		[null, []],
	];
	const candidates = new Map();
	const rank = () => recommendations([...candidates.values()], profile, undefined, likes);
	let ranked = [];
	const [subscribed, liked, interests, watched] = buckets.map(([, values]) => new Set(values));
	const score = video => subscribed.has(video.channelId) ? 4 : liked.has(video.channelId) ? 3
		: interests.has(video.category) ? 2 : watched.has(video.channelId) ? 1 : 0;
	for (const [index, [attribute, values]] of buckets.entries()) {
		const priority = 4 - index;
		const match = attribute ? split(values, GROUP, PAGES_PER_BUCKET).map(group => [db.equal(attribute, group)]) : [[]];
		const streams = match.map(filters => ({filters: [...filters, ...(retention?.filters ?? []), ...ORDER]}));
		let pages = 0;
		while (streams.some(stream => !stream.done) && pages < PAGES_PER_BUCKET) {
			for (const stream of streams) {
				if (stream.done || pages >= PAGES_PER_BUCKET) continue;
				const batch = await db.page(TABLE, stream.filters, {limit: PAGE, cursor: stream.cursor});
				pages++;
				for (const row of batch) {
					if (!retention || retention.accept(row)) candidates.set(row.$id, fromRow(row));
				}
				stream.cursor = batch.at(-1)?.$id;
				stream.lastDate = batch.at(-1)?.publishedAt;
				stream.done = batch.length < PAGE;
			}
			ranked = rank();
			if (ranked.length === MAX_RESULTS) {
				const tail = ranked.at(-1), tailScore = score(tail);
				if (tailScore > priority || (tailScore === priority &&
					streams.every(stream => stream.done || stream.lastDate < tail.publishedAt))) return ranked;
			}
		}
		if (ranked.length === MAX_RESULTS && score(ranked.at(-1)) >= priority) return ranked;
	}
	return ranked;
}
