import { readFileSync, writeFileSync } from 'node:fs';
const t = JSON.parse(readFileSync(new URL('./src/tokens.json', import.meta.url), 'utf8'));
// The first theme is the root's; any other sits under its data-theme (client#17: one theme, the decided look).
const [first, ...rest] = t.color.themes.map((x) => x.id);
const color = (theme) => t.color.tokens.map((c) => `  --${c.name}: ${c.value[theme]};`).join('\n');
const shadow = (theme) => t.shadow.tokens.map((s) => `  --${s.name}: ${s.value[theme]};`).join('\n');
const flat = (group) => group.tokens.map((x) => `  --${x.name}: ${x.value};`).join('\n');
const lines = ['/* Generated from src/tokens.json by scripts-tokens-to-css.mjs; do not edit. */', ':root {'];
lines.push(color(first), shadow(first), flat(t.spacing), flat(t.radius), flat(t.size));
for (const [name, family] of Object.entries(t.type.families)) lines.push(`  --font-${name}: ${family};`);
lines.push('}');
for (const theme of rest) lines.push(`:root[data-theme="${theme}"] {`, color(theme), shadow(theme), '}');
lines.push('body { margin: 0; background: var(--ground); color: var(--text); font-family: var(--font-ui); }');
writeFileSync(new URL('./src/theme.css', import.meta.url), lines.join('\n') + '\n');
