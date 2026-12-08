'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('child_process');
const { listFiles, repoPath } = require('../lib/repo');

const shellFiles = [
  ...listFiles('.claude/hooks', (e) => e.isFile() && e.name.endsWith('.sh')),
  ...listFiles('.claude/scripts', (e) => e.isFile() && e.name.endsWith('.sh')),
  '.claude/statusline.sh',
];

const hasBash = spawnSync('bash', ['-c', 'exit 0']).status === 0;

test('shell hook and script files exist', () => {
  assert.ok(shellFiles.length > 0, 'no shell files found');
});

for (const file of shellFiles) {
  test(`${file} passes bash -n syntax check`, { skip: !hasBash && 'bash not available' }, () => {
    const result = spawnSync('bash', ['-n', repoPath(file)], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
  });
}
