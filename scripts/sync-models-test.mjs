#!/usr/bin/env node
// Proves scripts/sync-models.mjs keeps the app's catalogue honest.
// Run: node scripts/sync-models-test.mjs
import { spawnSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const dir = mkdtempSync(join(tmpdir(), 'syncmodels-'));
let failed = 0;
const check = (ok, label, extra = '') => {
  if (ok) return console.log('PASS ' + label);
  failed++;
  console.log('FAIL ' + label + (extra ? '\n  ' + extra : ''));
};

// 1. the script prints a catalogue whose ids match the gateway
const printed = spawnSync('node', ['scripts/sync-models.mjs'], { encoding: 'utf8' });
check(printed.status === 0, 'sync-models exits 0', printed.stderr);
let block = {};
try { block = JSON.parse(printed.stdout); } catch { /* asserted below */ }
check(Object.keys(block).length > 0, 'sync-models prints JSON');

const live = await (await fetch('https://ai.apibrother.com/v1/models')).json();
const liveIds = (live.data || []).map((m) => m.id).sort().join(',');
const gotIds = Object.keys(block.apibrother?.models || {}).sort().join(',');
check(gotIds === liveIds, 'the model list equals the gateway catalogue', `want ${liveIds}\n  got  ${gotIds}`);

// 2. no reasoning ladder the router cannot honour
const flash = block.apibrother?.models?.['deepseek-v4.1-flash']?.capabilities?.reasoning;
check(JSON.stringify(flash?.effort) === '["low","high"]', 'hero offers only low/high', JSON.stringify(flash?.effort));
check(flash?.budget?.max === 8192, 'the budget ceiling matches applyEffort (8192)');
const fast = block.apibrother?.models?.['deepseek-v4.1-flash-fast']?.capabilities?.reasoning;
check(fast?.supported === false, 'the fast route offers no thinking');

// 3. --write merges into a config without disturbing other keys
const cfg = join(dir, 'opencode.jsonc');
writeFileSync(cfg, JSON.stringify({ plugin: ['keep-me'], providers: { other: { name: 'Other' } } }, null, 2));
const wrote = spawnSync('node', ['scripts/sync-models.mjs', '--write', cfg], { encoding: 'utf8' });
check(wrote.status === 0, 'sync-models --write exits 0', wrote.stderr);
const after = JSON.parse(readFileSync(cfg, 'utf8'));
check(after.plugin?.[0] === 'keep-me', 'an unrelated key survives the write');
check(!!after.providers?.other, 'another provider survives the write');
check(Object.keys(after.providers?.apibrother?.models || {}).length > 0, 'the gateway models are written');
check(!!after.providers?.aibrother, 'the legacy id is written too');

process.exit(failed ? 1 : 0);
