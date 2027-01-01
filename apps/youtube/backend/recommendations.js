export function recommendations(videos, {subscriptions = [], ratings = [], dismissals = [], preferences = [], history = []}, currentId) {
	const subscribed = new Set(subscriptions.map(row => row.channelId));
	const excluded = new Set(dismissals.map(row => row.videoId));
	const byId = new Map(videos.map(video => [video.videoId, video]));
	const likedChannels = new Set();
	for (const row of ratings) {
		if (row.rating === 'dislike') excluded.add(row.videoId);
		if (row.rating === 'like' && byId.has(row.videoId)) likedChannels.add(byId.get(row.videoId).channelId);
	}
	const preference = preferences[0];
	const interests = new Set(preference?.interests || []);
	// YouTube's "Science & Technology" holds the videos of both topics.
	const interested = category => interests.has(category) || (category || '').split(' & ').some(name => interests.has(name));
	const watchedChannels = new Set();
	if (preference?.historyEnabled) {
		for (const row of history) {
			watchedChannels.add(row.channelId);
			excluded.add(row.videoId);
		}
	}
	const ranked = videos.filter(video => video.videoId !== currentId && !excluded.has(video.videoId)).map(video => ({
		video, score: subscribed.has(video.channelId) ? 4 : likedChannels.has(video.channelId) ? 3
			: interested(video.category) ? 2 : watchedChannels.has(video.channelId) ? 1 : 0,
	}));
	ranked.sort((a, b) => b.score - a.score || b.video.publishedAt.localeCompare(a.video.publishedAt)
		|| a.video.videoId.localeCompare(b.video.videoId));
	const result = [], counts = new Map();
	for (const {video} of ranked) {
		const count = counts.get(video.channelId) || 0;
		if (count >= 3) continue;
		counts.set(video.channelId, count + 1);
		const {videoId: id, title, channelId, category, publishedAt} = video;
		const thumbnail = `https://i.ytimg.com/vi/${id}/mqdefault.jpg`;
		result.push({id, title, channelId, thumbnail, category, publishedAt});
		if (result.length === 24) break;
	}
	return result;
}
