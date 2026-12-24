const assert = require("node:assert/strict");
const fs = require("node:fs");
require("../App/ReaderWeb/position.js");

const cases = JSON.parse(fs.readFileSync(__dirname + "/Fixtures/PositionText.json", "utf8"));
for (const { parts, normalized, count } of cases) {
    const indexed = globalThis.LockReaderPosition.indexText(parts);
    assert.equal(indexed.text, normalized);
    assert.equal(indexed.starts.length, count);
}
console.log(`${cases.length} shared position fixtures passed`);
