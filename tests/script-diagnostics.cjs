const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const vm = require('node:vm');

let inspect;
let reads = 0;
const site = 'https://player.example';
const cdn = 'https://cdn.jsdelivr.net';
const candidate = cdn + '/npm/disable-devtool@0.3.8/disable-devtool.min.js';
const entries = [
  {name:candidate + '?private=1', initiatorType:'script'},
  {name:candidate + '#hash', initiatorType:'script'},
  {name:cdn + '/npm/unrelated/player.js', initiatorType:'script'},
  {name:cdn + '/npm/disable-devtool-helper', initiatorType:'script'},
  {name:cdn + '/npm/disable-devtool@0.3.8/other.js', initiatorType:'script'},
  {name:'https://different.example/npm/disable-devtool', initiatorType:'script'},
  {name:cdn + '/npm/disable-devtool', initiatorType:'fetch'},
];
vm.runInNewContext(readFileSync('extension/script-diagnostics.js', 'utf8'), {
  URL, location:{origin:site},
  chrome:{runtime:{onMessage:{addListener(listener) { inspect = listener; }}}},
  performance:{getEntriesByType(type) { assert.equal(type, 'resource'); reads++; return entries; }},
});
assert.equal(reads, 0);
const request = {action:'inspect-devtools-script', origin:site};
const unexpected = () => assert.fail('Unexpected response');
inspect({...request, action:'unrelated'}, {}, unexpected);
inspect({...request, origin:'https://sub.player.example'}, {}, unexpected);
inspect({...request, origin:'http://player.example'}, {}, unexpected);
assert.equal(reads, 0);
const originalEntries = structuredClone(entries);
inspect(request, {}, matches => assert.deepEqual(Array.from(matches), [candidate]));
assert.deepEqual(entries, originalEntries);
entries.splice(0, 2);
inspect(request, {}, matches => assert.deepEqual(Array.from(matches), []));
console.log('Script diagnostics: explicit request, exact origin, candidate filtering and read-only behavior pass');
