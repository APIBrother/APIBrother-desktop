#!/usr/bin/env node
// Proves the shipped catalogue is the one model we sell and still matches the
// gateway. Run: node scripts/sync-models-test.mjs
//
// Offline (a drift check needs the live catalogue): node scripts/sync-models-test.mjs --offline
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
const run = (...args) => spawnSync('node', ['scripts/sync-models.mjs', ...args], { encoding: 'utf8' });

// 1. What we ship: exactly one model, the customer-facing name, no tier ids.
const shipped = JSON.parse(readFileSync('scripts/models.json', 'utf8'));
const models = shipped.models || {};
check(shipped.provider === 'apibrother', 'the provider is apibrother', shipped.provider);
check(JSON.stringify(Object.keys(models)) === '["brocode"]', 'one model, published as brocode', Object.keys(models).join(','));
check(models.brocode?.name === 'DeepSeek V4.1 Flash', 'the picker reads DeepSeek V4.1 Flash', models.brocode?.name);

// 2. The block we render is that same one-model catalogue.
const printed = run();
check(printed.status === 0, 'sync-models exits 0', printed.stderr);
let block = {};
try { block = JSON.parse(printed.stdout); } catch { /* asserted below */ }
check(JSON.stringify(block.apibrother?.models) === JSON.stringify(models), 'the provider block is the shipped catalogue');

// 3. It still matches the gateway. Drift means run: node scripts/sync-models.mjs --update
if (!process.argv.includes('--offline')) {
  const live = run('--live');
  if (live.status !== 0) {
    check(false, 'the gateway catalogue is readable (use --offline to skip)', live.stderr.trim());
  } else {
    const drifted = JSON.parse(live.stdout);
    check(JSON.stringify(drifted.models) === JSON.stringify(models), 'the shipped catalogue matches the gateway (run sync-models.mjs --update if it drifted)', `gateway\n  ${JSON.stringify(drifted.models)}\n  shipped\n  ${JSON.stringify(models)}`);
  }
}

// 4. --write merges into a config without disturbing other keys.
const cfg = join(dir, 'opencode.jsonc');
writeFileSync(cfg, JSON.stringify({ plugin: ['keep-me'], providers: { other: { name: 'Other' } } }, null, 2));
const wrote = run('--write', cfg);
check(wrote.status === 0, 'sync-models --write exits 0', wrote.stderr);
const after = JSON.parse(readFileSync(cfg, 'utf8'));
check(after.plugin?.[0] === 'keep-me', 'an unrelated key survives the write');
check(!!after.providers?.other, 'another provider survives the write');
check(JSON.stringify(after.providers?.apibrother?.models) === JSON.stringify(models), 'the shipped catalogue is written');

process.exit(failed ? 1 : 0);
