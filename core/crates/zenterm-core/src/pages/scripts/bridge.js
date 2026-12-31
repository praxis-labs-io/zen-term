// The checks `window.zen.send` makes before a message leaves the page, as a function of the byte limit that answers
// a function from the value to its JSON. It throws why a value is no message.
(limit) => (value) => {
    let json;
    try {
        json = JSON.stringify(value);
    } catch (error) {
        throw new TypeError(error && error.message ? error.message : 'Value cannot be serialized as JSON.');
    }
    if (json === undefined) {
        throw new TypeError('Value cannot be serialized as JSON.');
    }
    if (new TextEncoder().encode(json).length > limit) {
        throw new RangeError('Message exceeds 16 KiB.');
    }
    if (/<\/?zen/i.test(json)) {
        throw new Error('Message cannot contain a <zen or </zen tag.');
    }
    return json;
}
