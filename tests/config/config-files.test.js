'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { readRepoFile } = require('../lib/repo');

test('.claude/settings.json is valid JSON', () => {
  assert.doesNotThrow(() => JSON.parse(readRepoFile('.claude/settings.json')));
});

test('project.yaml declares schema_version', () => {
  assert.match(readRepoFile('project.yaml'), /^schema_version:\s*\d+/m);
});

test('project.yaml does not pin rigor-controlled knobs', () => {
  // Per the comment in project.yaml, these must stay out of the file so the
  // modes.rigor expansion keeps working.
  const forbidden = [
    'review_mode',
    'workflow',
    'density',
    'level',
    'story_granularity',
    'size',
  ];
  const text = readRepoFile('project.yaml');
  const uncommented = text
    .split(/\r?\n/)
    .filter((line) => !line.trimStart().startsWith('#'));
  for (const key of forbidden) {
    const re = new RegExp(`^\\s*${key}:`, 'm');
    assert.ok(!re.test(uncommented.join('\n')), `project.yaml must not set "${key}"`);
  }
});
