// Count specified CSS in real source screens. Each page counts a shared sheet once.
// Dependencies come from the reader's package (POSTCSS_ROOT can point at an installed reader).
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
const require = createRequire(process.env.POSTCSS_ROOT || new URL('../../reader/package.json', import.meta.url));
const postcss = require('postcss');
const { parse } = await import(pathToFileURL(require.resolve('parse5')).href);
const scratch = process.env.H2F_SCRATCH ?? 'scratch';
const pilot = path.join(scratch, 'htmlpilot');
const corpus = process.env.H2F_CORPUS ?? '';
const catalog = path.join(corpus, 'packages/design_catalog/catalog');
const out = process.argv[2] || path.join(scratch, 'h2f/helpers/I-b');
const lines = file => new Set(fs.readFileSync(file,'utf8').trim().split(/\r?\n/));
const inputs = [
  { name: 'pilot', root: pilot, deny: lines(path.join(scratch,'h2f/fixtures/general-heldout.txt')) },
  { name: 'catalog', root: catalog, deny: lines(path.join(corpus,'heldout.txt')) },
];
function* pages(dir) {
  for (const e of fs.readdirSync(dir, {withFileTypes: true})) {
    const file = path.join(dir,e.name);
    if (e.isDirectory() && !['src','node_modules','.git'].includes(e.name)) yield* pages(file);
    else if (e.isFile() && e.name.endsWith('.html')) yield file;
  }
}
function html(node, css, links) {
  const a = Object.fromEntries((node.attrs || []).map(v=>[v.name, v.value]));
  if (a.style) css.push('x{' + a.style + '}');
  if (node.tagName === 'style') css.push(node.childNodes.map(n=>n.value || '').join(''));
  if (node.tagName === 'link' && /\bstylesheet\b/i.test(a.rel || '') && a.href) links.push(a.href);
  for (const child of node.childNodes || []) html(child, css, links);
}
const cache = new Map();
function declarations(css) {
  if (cache.has(css)) return cache.get(css);
  const tree = postcss.parse(css), pairs = [], imports = [];
  tree.walkDecls(d => {
    if (d.prop.startsWith('--')) return;
    for (let a = d.parent; a; a = a.parent)
      if (a.type === 'atrule' && /^(font-face|property|counter-style)$/i.test(a.name)) return;
    pairs.push([d.prop.toLowerCase(), d.value.trim()]);
  });
  tree.walkAtRules(/^import$/i, at => {
    const match = /^(?:url\(\s*)?(?:["']([^"']+)["']|([^\s)"';]+))/.exec(at.params);
    if (match) imports.push(match[1] || match[2]);
  });
  const result = {pairs, imports};
  cache.set(css, result);
  return result;
}
const inventory = {};
for (const {name, root, deny} of inputs) {
  const records = new Map(), names = [], skipped = new Map();
  let declarationCount = 0;
  for (const file of [...pages(root)].sort()) {
    const rel = path.relative(root,file);
    if (deny.has(rel)) continue;
    if (name === 'pilot' && !(rel.includes('/site/') || /\/concepts\/[^/]+\/[^/]+\.html$/.test(rel))) continue;
    if (name === 'catalog' && !rel.startsWith('ios/')) continue;
    const css = [], links = [], seen = new Set(), used = new Set();
    html(parse(fs.readFileSync(file,'utf8')), css, links);
    const site = rel.includes('/site/') ? path.join(root,rel.split('/site/')[0],'site') : root;
    const pageNumber = names.length;
    names.push(rel);
    const skip = reason => skipped.set(reason,(skipped.get(reason) || 0)+1);
    function include(href, base) {
      if (/^(?:[a-z][\w.+-]*:|\/\/)/i.test(href)) {skip('remote ' + href.split('?')[0]); return;}
      const local = decodeURIComponent(href.split(/[?#]/)[0]);
      const sheet = local.startsWith('/') ? path.join(site,local) : path.resolve(base,local);
      if (seen.has(sheet)) return;
      seen.add(sheet);
      if (!sheet.startsWith(root + '/') || !fs.existsSync(sheet)) {skip('missing local ' + local); return;}
      count(fs.readFileSync(sheet,'utf8'),path.dirname(sheet));
    }
    function count(text, base) {
      const {pairs, imports} = declarations(text);
      for (const [prop, value] of pairs) {
        const key = prop + '\t' + value;
        const record = records.get(key) || {prop, value, declarations:0, pages:0n};
        record.declarations++;
        records.set(key,record);
        used.add(key);
        declarationCount++;
      }
      for (const href of imports) include(href,base);
    }
    for (const text of css) count(text,path.dirname(file));
    for (const href of links) include(href,path.dirname(file));
    const bit = 1n << BigInt(pageNumber);
    for (const key of used) records.get(key).pages |= bit;
  }
  inventory[name] = {pages:names, declarationCount, skipped:Object.fromEntries(skipped),
    pairs:[...records.values()].map(r=>({...r,pages:r.pages.toString(16)}))};
  console.log(name, names.length, 'pages,', declarationCount,'declarations,',records.size,'property/value pairs');
}
fs.writeFileSync(path.join(out,'css-usage.json'), JSON.stringify(inventory)+'\n');
