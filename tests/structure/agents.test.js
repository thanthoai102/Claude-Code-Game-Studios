'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('path');
const { listFiles, readRepoFile, parseFrontmatter } = require('../lib/repo');

const AGENTS_DIR = '.claude/agents';
const agentFiles = listFiles(AGENTS_DIR, (e) => e.isFile() && e.name.endsWith('.md'));

test('agents directory contains agents', () => {
  assert.ok(agentFiles.length > 0, `no agent files under ${AGENTS_DIR}`);
});

for (const file of agentFiles) {
  const agentName = path.basename(file, '.md');

  test(`agent "${agentName}" has frontmatter with name, description, tools and model`, () => {
    const fm = parseFrontmatter(readRepoFile(file));
    assert.ok(fm, `${file} has no frontmatter block`);
    assert.equal(fm.name, agentName, 'frontmatter name must match file name');
    assert.ok(fm.description && fm.description.length > 0, 'description is required');
    assert.ok(fm.tools && fm.tools.length > 0, 'tools is required');
    assert.ok(fm.model && fm.model.length > 0, 'model is required');
  });
}
