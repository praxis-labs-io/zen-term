// The end of the function `page.eval` runs, after its script set `value`: the value's JSON, or why it has none, so a
// value JSON cannot encode throws rather than answering null.
if (value === undefined) return 'null';
let json;
try { json = JSON.stringify(value); } catch (error) { return { unencodable: String(error.message) }; }
if (json === undefined) return { unencodable: `it is a ${typeof value}.` };
return json;
