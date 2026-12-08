#!/usr/bin/env node
'use strict';

// Runs every *.test.js file under tests/ with Node's built-in test runner.
// No dependencies: Node 18.19+ or 20+ is enough.

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

function findTests(dir) {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      out.push(...findTests(full));
    } else if (entry.name.endsWith('.test.js')) {
      out.push(full);
    }
  }
  return out.sort();
}

const files = findTests(__dirname);
if (files.length === 0) {
  console.error('No test files found under tests/');
  process.exit(1);
}

const result = spawnSync(process.execPath, ['--test', ...files], {
  stdio: 'inherit',
});

if (result.error) {
  console.error(result.error.message);
  process.exit(1);
}
process.exit(result.status === null ? 1 : result.status);
