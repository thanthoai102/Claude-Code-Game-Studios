'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..');

function repoPath(...parts) {
  return path.join(ROOT, ...parts);
}

function listFiles(dir, predicate) {
  const abs = repoPath(dir);
  if (!fs.existsSync(abs)) return [];
  return fs
    .readdirSync(abs, { withFileTypes: true })
    .filter((entry) => predicate(entry))
    .map((entry) => path.join(dir, entry.name))
    .sort();
}

function readRepoFile(rel) {
  return fs.readFileSync(repoPath(rel), 'utf8');
}

/**
 * Parses the leading YAML frontmatter block (--- ... ---) of a Markdown file.
 * Only flat `key: value` lines are supported, which is all the framework uses.
 * Returns null when the file has no frontmatter block.
 */
function parseFrontmatter(text) {
  const match = /^---\r?\n([\s\S]*?)\r?\n---(\r?\n|$)/.exec(text);
  if (!match) return null;
  const fields = {};
  for (const line of match[1].split(/\r?\n/)) {
    const kv = /^([A-Za-z_][\w-]*):\s*(.*)$/.exec(line);
    if (!kv) continue;
    let value = kv[2].trim();
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1);
    }
    fields[kv[1]] = value;
  }
  return fields;
}

module.exports = { ROOT, repoPath, listFiles, readRepoFile, parseFrontmatter };
