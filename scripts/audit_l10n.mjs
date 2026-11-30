#!/usr/bin/env node
/**
 * ALIVE Nigeria Localization Auditor
 *
 * 1. Verifies 100% key and ICU placeholder parity across app_en/yo/ig/ha.arb.
 * 2. Scans member-facing Dart UI files (lib/screens/* excluding admin, lib/widgets/*)
 *    for hardcoded English Text('...') literals and prints a per-module scorecard.
 *
 * Usage:
 *   node scripts/audit_l10n.mjs
 *   node scripts/audit_l10n.mjs --strict   (exits 1 if ARB parity errors exist)
 */
import fs from 'node:fs';
import path from 'node:path';

const ROOT = process.cwd();
const L10N_DIR = path.join(ROOT, 'lib', 'l10n');
const LOCALES = ['en', 'yo', 'ig', 'ha'];
const strict = process.argv.includes('--strict');

function extractPlaceholders(str) {
  if (typeof str !== 'string') return [];
  const matches = str.match(/\{[a-zA-Z0-9_]+\}/g) || [];
  return [...new Set(matches)].sort();
}

// 1. ARB Parity & Placeholder Check
const arbs = {};
for (const loc of LOCALES) {
  const filePath = path.join(L10N_DIR, `app_${loc}.arb`);
  arbs[loc] = JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

const enKeys = Object.keys(arbs.en).filter((k) => !k.startsWith('@'));
let parityErrors = 0;

console.log(`=== ARB Parity Audit (${enKeys.length} keys in app_en.arb) ===`);
for (const loc of LOCALES.slice(1)) {
  const locKeys = new Set(Object.keys(arbs[loc]).filter((k) => !k.startsWith('@')));
  const missing = enKeys.filter((k) => !locKeys.has(k));
  const extra = [...locKeys].filter((k) => !arbs.en.hasOwnProperty(k));
  const placeholderMismatches = [];

  for (const k of enKeys) {
    if (!locKeys.has(k)) continue;
    const enPh = extractPlaceholders(arbs.en[k]);
    const locPh = extractPlaceholders(arbs[loc][k]);
    if (enPh.join(',') !== locPh.join(',')) {
      placeholderMismatches.push({ key: k, en: enPh, [loc]: locPh });
    }
  }

  console.log(
    `  app_${loc}.arb: ${locKeys.size} keys | missing: ${missing.length} | extra: ${extra.length} | placeholder mismatches: ${placeholderMismatches.length}`
  );
  if (missing.length > 0) console.log('    Missing:', missing.slice(0, 10));
  if (extra.length > 0) console.log('    Extra:', extra.slice(0, 10));
  if (placeholderMismatches.length > 0) console.log('    Placeholder mismatches:', placeholderMismatches.slice(0, 10));

  parityErrors += missing.length + extra.length + placeholderMismatches.length;
}

// 2. Member UI Coverage Scorecard
function walkDart(dir, results = []) {
  if (!fs.existsSync(dir)) return results;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      // Skip Admin screens per approved scope
      if (full.includes(`${path.sep}screens${path.sep}admin`)) continue;
      walkDart(full, results);
    } else if (entry.isFile() && entry.name.endsWith('.dart')) {
      results.push(full);
    }
  }
  return results;
}

const uiFiles = [
  ...walkDart(path.join(ROOT, 'lib', 'screens')),
  ...walkDart(path.join(ROOT, 'lib', 'widgets')),
];

const moduleStats = new Map();
const textLiteralRegex = /\bText\s*\(\s*(['"])([A-Za-z][^'"$\n]{2,})\1/g;

for (const file of uiFiles) {
  const rel = path.relative(path.join(ROOT, 'lib'), file).replace(/\\/g, '/');
  const parts = rel.split('/');
  const mod = parts[0] === 'screens' ? `screens/${parts[1]}` : 'widgets';
  const src = fs.readFileSync(file, 'utf8');
  const usesL10n =
    src.includes('translationProvider') ||
    src.includes('appLocalizationsProvider') ||
    src.includes('AppLocalizations') ||
    src.includes('.l10n');

  let literalCount = 0;
  while (textLiteralRegex.exec(src) !== null) {
    literalCount++;
  }

  const stat = moduleStats.get(mod) || { files: 0, localizedFiles: 0, literals: 0 };
  stat.files++;
  if (usesL10n) stat.localizedFiles++;
  stat.literals += literalCount;
  moduleStats.set(mod, stat);
}

console.log('\n=== Member-Facing UI Localization Scorecard ===');
let totalFiles = 0;
let totalLocalized = 0;
let totalLiterals = 0;
const sorted = [...moduleStats.entries()].sort((a, b) => b[1].literals - a[1].literals);
for (const [mod, s] of sorted) {
  totalFiles += s.files;
  totalLocalized += s.localizedFiles;
  totalLiterals += s.literals;
  console.log(
    `  ${mod.padEnd(28)} files: ${String(s.localizedFiles).padStart(2)}/${String(s.files).padEnd(2)} | hardcoded Text(): ${s.literals}`
  );
}
const pct = totalFiles > 0 ? ((totalLocalized / totalFiles) * 100).toFixed(1) : '0.0';
console.log(`\nTotal member UI files with l10n: ${totalLocalized}/${totalFiles} (${pct}%) | hardcoded Text() literals: ${totalLiterals}`);

if (strict && parityErrors > 0) {
  console.error(`\nFAIL: ${parityErrors} ARB parity error(s) found.`);
  process.exit(1);
}
