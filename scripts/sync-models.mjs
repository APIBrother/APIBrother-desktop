#!/usr/bin/env node
// The customer's model catalogue: one model, DeepSeek V4.1 Flash, published as
// the alias `brocode`. The gateway routes that alias to the hero id; its other
// ids are routing devices, not products, so they never reach a picker.
//
//   node scripts/sync-models.mjs                  # print the provider block
//   node scripts/sync-models.mjs --live           # print the catalogue the gateway implies (no write)
//   node scripts/sync-models.mjs --update         # rewrite scripts/models.json from the gateway
//   node scripts/sync-models.mjs --write <file>   # replace our provider block in a config
//
// scripts/models.json is the offline fallback the app ships with; the drift test
// (scripts/sync-models-test.mjs) fails when it stops matching the gateway.
//
// No dependencies. Node 18+.

import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const GATEWAY = process.env.AIBROTHER_GATEWAY || 'https://ai.apibrother.com';
const HERE = dirname(fileURLToPath(import.meta.url));
const CATALOGUE = join(HERE, 'models.json');
const PUBLIC_ID = 'brocode';
const HERO_UPSTREAM = 'deepseek-v4.1-flash';

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const value = (name) => args[args.indexOf(name) + 1];

// The hero's row, presented as the only model we sell. Everything the customer
// sees comes from the gateway's display_name, so a rename upstream is a change
// the drift test reports, not a line someone forgets to edit.
function collapse(rows) {
  const hero = rows.find((m) => m.id === HERO_UPSTREAM);
  if (!hero) {
    throw new Error(`the gateway no longer serves ${HERO_UPSTREAM}; ${PUBLIC_ID} would route nowhere`);
  }
  return {
    source: `${GATEWAY}/v1/models`,
    provider: 'apibrother',
    models: {
      [PUBLIC_ID]: {
        name: hero.display_name || hero.name,
        // Both numbers come from the gateway. `output` used to be hardcoded to
        // 131072 here, which under-sold the model by 3x; the gateway now states
        // the lab's 384k cap, and the context window is a fallback only.
        limit: {
          context: Number(hero.context_window) || 0,
          output: Number(hero.max_output_tokens) || Number(hero.context_window) || 0,
        },
        // What the router honours for this route (applyEffort maps everything
        // onto these two and caps the budget at 8192).
        capabilities: {
          reasoning: {
            supported: true,
            toggle: true,
            effort: ['low', 'high'],
            budget: { min: 1024, max: 8192 },
          },
        },
      },
    },
  };
}

async function fromGateway() {
  const res = await fetch(`${GATEWAY}/v1/models`);
  if (!res.ok) throw new Error(`could not read ${GATEWAY}/v1/models: HTTP ${res.status}`);
  const body = await res.json();
  const rows = Array.isArray(body.data) ? body.data : [];
  if (!rows.length) throw new Error('the gateway returned no models; refusing to write an empty catalogue');
  return collapse(rows);
}

function providerBlock(catalogue) {
  return {
    [catalogue.provider]: {
      name: 'APIBrother',
      env: ['AIBROTHER_API_KEY'],
      settings: { baseURL: `${GATEWAY}/v1` },
      models: catalogue.models,
    },
  };
}

if (flag('--live')) {
  console.log(JSON.stringify(await fromGateway(), null, 2));
  process.exit(0);
}

if (flag('--update')) {
  const catalogue = await fromGateway();
  writeFileSync(CATALOGUE, JSON.stringify(catalogue, null, 2) + '\n');
  console.log(`${CATALOGUE}: ${Object.keys(catalogue.models).length} model(s)`);
  process.exit(0);
}

const catalogue = JSON.parse(readFileSync(CATALOGUE, 'utf8'));
const block = providerBlock(catalogue);
const writeAt = args.indexOf('--write');
if (writeAt === -1) {
  console.log(JSON.stringify(block, null, 2));
  process.exit(0);
}

const target = value('--write');
if (!target) {
  console.error('--write needs a file path');
  process.exit(1);
}

// Replace only the provider key we own, leaving the rest of the config intact.
const raw = readFileSync(target, 'utf8');
const parsed = JSON.parse(raw.replace(/^\s*\/\/.*$/gm, ''));
parsed.providers = { ...(parsed.providers || {}), ...block };
writeFileSync(target, JSON.stringify(parsed, null, 2) + '\n');
console.log(`${target}: ${Object.keys(block[catalogue.provider].models).length} model(s) under ${catalogue.provider}`);
