'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const { repoPath, listFiles, readRepoFile, parseFrontmatter } = require('../lib/repo');

const SKILLS_DIR = '.claude/skills';
const skillDirs = listFiles(SKILLS_DIR, (e) => e.isDirectory());

test('skills directory contains skills', () => {
  assert.ok(skillDirs.length > 0, `no skill directories under ${SKILLS_DIR}`);
});

for (const dir of skillDirs) {
  const skillName = path.basename(dir);

  test(`skill "${skillName}" has a SKILL.md with frontmatter`, () => {
    const file = path.join(dir, 'SKILL.md');
    assert.ok(fs.existsSync(repoPath(file)), `${file} is missing`);
    const fm = parseFrontmatter(readRepoFile(file));
    assert.ok(fm, `${file} has no frontmatter block`);
    assert.equal(fm.name, skillName, `frontmatter name must match directory name`);
    assert.ok(fm.description && fm.description.length > 0, 'description is required');
    assert.ok(fm.description.length <= 1024, 'description must be 1024 characters or fewer');
    assert.ok(!/[<>]/.test(fm.description), 'description must not contain angle brackets');
  });
}
