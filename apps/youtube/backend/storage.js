export class BackendError extends Error {
	constructor(message, status) {
		super(message);
		this.status = status;
	}
}

// The tables of the app's database as `credential` may see them: the
// function's own key for the shared catalog, or the caller's JWT, to which
// Appwrite's row security answers only the caller's rows.
export function storage(credential) {
	const endpoint = process.env.APPWRITE_FUNCTION_API_ENDPOINT;
	const project = process.env.APPWRITE_FUNCTION_PROJECT_ID;
	const base = '/tablesdb/video-browser/tables/';
	async function request(method, path, body) {
		let response;
		try {
			response = await fetch(endpoint + path, {method,
				headers: {'X-Appwrite-Project': project, ...credential, 'Content-Type': 'application/json'},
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
	// One cursor page; indexed readers choose their own total row/request budgets.
	async function page(table, filters = [], {limit = 100, cursor} = {}) {
		const queries = [...filters, {method: 'limit', values: [limit]}];
		if (cursor) queries.push({method: 'cursorAfter', values: [cursor]});
		const params = new URLSearchParams({total: 'false'});
		queries.forEach((query, index) => params.append(`queries[${index}]`, JSON.stringify(query)));
		const result = await request('GET', base + table + '/rows?' + params);
		if (result.status !== 200 || !Array.isArray(result.data?.rows))
			throw new BackendError('Could not load the records.', result.status);
		return result.data.rows;
	}
	async function list(table, filters = []) {
		const rows = [];
		let cursor;
		do {
			const batch = await page(table, filters, {cursor});
			rows.push(...batch);
			cursor = batch.length === 100 ? batch.at(-1).$id : null;
		} while (cursor);
		return rows;
	}
	async function save(table, id, data) {
		let result = await request('POST', base + table + '/rows', {rowId: id, data});
		if (result.status === 409)
			result = await request('PATCH', base + table + '/rows/' + id, {data});
		if (result.status >= 300)
			throw new BackendError('Could not save catalog metadata: ' + (result.data?.message || 'HTTP ' + result.status));
		return result.data;
	}
	async function remove(table, id) {
		const result = await request('DELETE', base + table + '/rows/' + id);
		if (result.status >= 300 && result.status !== 404) throw new BackendError('Could not remove the record.');
	}
	return {equal, page, list, save, remove};
}
