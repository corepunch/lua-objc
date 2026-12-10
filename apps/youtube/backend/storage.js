export class BackendError extends Error {}

export function storage(key) {
	const endpoint = process.env.APPWRITE_FUNCTION_API_ENDPOINT;
	const project = process.env.APPWRITE_FUNCTION_PROJECT_ID;
	const base = '/tablesdb/video-browser/tables/';
	async function request(method, path, body) {
		let response;
		try {
			response = await fetch(endpoint + path, {method,
				headers: {'X-Appwrite-Project': project, 'X-Appwrite-Key': key, 'Content-Type': 'application/json'},
				body: body && JSON.stringify(body)});
		} catch (error) {
			if (!(error instanceof TypeError)) throw error;
			throw new BackendError('Could not reach the database.');
		}
		const text = await response.text();
		let data;
		try { data = text ? JSON.parse(text) : null; }
		catch (error) {
			if (!(error instanceof SyntaxError)) throw error;
			throw new BackendError('The database returned an unreadable response.');
		}
		return {status: response.status, data};
	}
	const equal = (attribute, value) => ({method: 'equal', attribute, values: Array.isArray(value) ? value : [value]});
	async function list(table, filters = []) {
		const rows = [];
		let cursor;
		do {
			const queries = [...filters, {method: 'limit', values: [100]}];
			if (cursor) queries.push({method: 'cursorAfter', values: [cursor]});
			const params = new URLSearchParams();
			queries.forEach((query, index) => params.append(`queries[${index}]`, JSON.stringify(query)));
			const result = await request('GET', base + table + '/rows?' + params);
			if (result.status !== 200 || !Array.isArray(result.data?.rows))
				throw new BackendError('Could not load the records.');
			rows.push(...result.data.rows);
			cursor = result.data.rows.length === 100 ? result.data.rows.at(-1).$id : null;
		} while (cursor);
		return rows;
	}
	async function save(table, id, data, permissions) {
		let result = await request('POST', base + table + '/rows', {rowId: id, data, permissions});
		if (result.status === 409)
			result = await request('PATCH', base + table + '/rows/' + id, {data});
		if (result.status >= 300) throw new BackendError(table.startsWith('catalog-')
			? 'Could not save catalog metadata: ' + (result.data?.message || 'HTTP ' + result.status)
			: 'Could not save the record.');
		return result.data;
	}
	async function update(table, id, data) {
		const result = await request('PATCH', base + table + '/rows/' + id, {data});
		if (result.status >= 300) throw new BackendError('Could not update the record.');
		return result.data;
	}
	async function remove(table, id) {
		const result = await request('DELETE', base + table + '/rows/' + id);
		if (result.status >= 300 && result.status !== 404) throw new BackendError('Could not remove the record.');
	}
	return {request, equal, list, save, update, remove};
}
