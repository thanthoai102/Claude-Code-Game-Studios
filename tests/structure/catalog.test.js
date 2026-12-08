'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { repoPath, readRepoFile } = require('../lib/repo');
const fs = require('fs');

const CATALOG = 'CCGS Skill Testing Framework/catalog.yaml';

// catalog.yaml is simple enough to read without a YAML parser: every skill
// entry is a `- name:` line followed by a `spec:` line for its test spec.
function catalogEntries(text) {
  const entries = [];
  let current = null;
  for (const line of text.split(/\r?\n/)) {
    const nameMatch = /^\s*- name:\s*(\S+)/.exec(line);
    if (nameMatch) {
      current = { name: nameMatch[1], spec: null };
      entries.push(current);
      continue;
    }
    const specMatch = /^\s*spec:\s*(\S.*)$/.exec(line);
    if (specMatch && current && current.spec === null) {
      const value = specMatch[1].trim().replace(/^["']|["']$/g, '');
      // An empty spec ("") means the skill has no spec yet; it is not a path.
      current.spec = value.length > 0 ? value : null;
    }
  }
  return entries;
}

test('catalog.yaml exists and lists entries', () => {
  assert.ok(fs.existsSync(repoPath(CATALOG)), `${CATALOG} is missing`);
  assert.ok(catalogEntries(readRepoFile(CATALOG)).length > 0, 'no entries parsed');
});

test('every catalog entry with a spec points to an existing spec file', () => {
  const missing = catalogEntries(readRepoFile(CATALOG))
    .filter((e) => e.spec && !fs.existsSync(repoPath(e.spec)))
    .map((e) => `${e.name} -> ${e.spec}`);
  assert.deepEqual(missing, [], 'catalog references missing spec files');
});
