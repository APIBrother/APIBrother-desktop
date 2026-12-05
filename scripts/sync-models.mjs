#!/usr/bin/env node
// Regenerate the desktop client's provider block from the gateway's own catalogue.
//
//   node scripts/sync-models.mjs                  # print the block
//   node scripts/sync-models.mjs --write <file>   # replace the block in a JSON/JSONC file
//
// The gateway's /v1/models is the single source of truth (contract 2 of the
// umbrella repo). This script is what stops the app shipping a model list that
// disagrees with what it talks to, which it did: it hardcoded three ids while the
// gateway served a different set.
//
// No dependencies. Node 18+.

import { readFileSync, writeFileSync } from 'node:fs';

const GATEWAY = process.env.AIBROTHER_GATEWAY || 'https://ai.apibrother.com';
const PROVIDER_ID = 'apibrother';
const LEGACY_ID = 'aibrother'; // kept while sessions written against it exist

// Which thinking levels each route actually honours. The router maps anything
// else onto these two (see router.js applyEffort), so offering more is a lie the
// picker then has to hide.
function reasoningFor(id) {
  if (id.endsWith('-fast')) return { supported: false };
  if (id === 'deepseek-v4.1-flash') {
    return { supported: true, toggle: true, effort: ['low', 'high'], budget: { min: 1024, max: 8192 } };
  }
  return { supported: false };
}

const res = await fetch(`${GATEWAY}/v1/models`);
if (!res.ok) {
  console.error(`could not read ${GATEWAY}/v1/models: HTTP ${res.status}`);
  process.exit(1);
}
const catalogue = await res.json();
const rows = Array.isArray(catalogue.data) ? catalogue.data : [];
if (!rows.length) {
  console.error('the gateway returned no models; refusing to write an empty catalogue');
  process.exit(1);
}

const models = {};
for (const m of rows) {
  const id = String(m.id || '');
  if (!id) continue;
  models[id] = {
    name: m.display_name || m.name || id,
    limit: { context: Number(m.context_window) || 0, output: 131072 },
    capabilities: { reasoning: reasoningFor(id) },
  };
}

function providerBlock(name) {
  return { name, env: ['AIBROTHER_API_KEY'], settings: { baseURL: `${GATEWAY}/v1` }, models };
}

const block = {
  [PROVIDER_ID]: providerBlock('APIBrother'),
  // Open sessions pinned to the old id keep resolving until they rotate.
  [LEGACY_ID]: providerBlock('APIBrother (legacy id)'),
};

const out = JSON.stringify(block, null, 2);
const writeAt = process.argv.indexOf('--write');
if (writeAt === -1) {
  console.log(out);
  process.exit(0);
}

const target = process.argv[writeAt + 1];
if (!target) {
  console.error('--write needs a file path');
  process.exit(1);
}

// Replace only the provider keys we own, leaving the rest of the config intact.
const raw = readFileSync(target, 'utf8');
const parsed = JSON.parse(raw.replace(/^\s*\/\/.*$/gm, ''));
parsed.providers = { ...(parsed.providers || {}), ...block };
writeFileSync(target, JSON.stringify(parsed, null, 2) + '\n');
console.log(`${target}: ${Object.keys(models).length} models under ${PROVIDER_ID} and ${LEGACY_ID}`);
