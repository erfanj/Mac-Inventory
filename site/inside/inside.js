// Shows what popular apps are made of. The map is the same as on the front page, see ../map.js.

import { TreemapView, formatSize } from '../map.js';
import { withAncestors } from '../treemap.js';

/** What a tile can be, in the order that Scripts/weigh-apps.py uses. */
const kinds = [
  { name: 'Browser engine', light: 0xf85c75, dark: 0xe37783 },
  { name: 'Code for Intel Macs', light: 0xe1ad21, dark: 0xc29600 },
  { name: 'Translations', light: 0x38cfc4, dark: 0x16b1b6 },
  { name: 'The app’s own code', light: 0x443dbb, dark: 0x6b42c1 },
  { name: 'Other files', light: 0x979aa1, dark: 0x73767d },
];
const [ENGINE, INTEL] = [0, 1];

function element(tag, properties = {}, ...children) {
  const result = Object.assign(document.createElement(tag), properties);
  result.append(...children);
  return result;
}

const color = ({ light, dark }) => `light-dark(#${light.toString(16)}, #${dark.toString(16)})`;
const percent = (share) => `${Math.round(share * 100)}%`;

// The apps as a tree

function folder(name, parent, app) {
  return { name, parent, app, children: [], size: 0, kind: 0 };
}

/** Puts the largest things first. A folder has the colour of the largest thing in it. */
function finish(node) {
  node.children.sort((a, b) => b.size - a.size);
  node.size = node.children.reduce((sum, child) => sum + child.size, 0);
  node.kind = node.children[0].kind;
  return node;
}

function makeTree(apps) {
  const root = folder('Popular apps', null, null);
  for (const app of apps) {
    const node = folder(app.name, root, app);
    const tiles = (list, parent) => list.map(([name, size, kind]) => ({ name, parent, app, children: null, size, kind }));
    node.children = tiles(app.own, node);
    if (app.engine) {
      const engine = folder('Browser engine', node, app);
      engine.children = tiles(app.engine, engine);
      node.children.push(finish(engine));
    }
    app.node = finish(node);
    app.engineSize = (app.engine ?? []).reduce((sum, [, size]) => sum + size, 0);
    app.intelSize = [...app.own, ...(app.engine ?? [])].reduce((sum, [, size, kind]) => sum + (kind === INTEL ? size : 0), 0);
    root.children.push(node);
  }
  return finish(root);
}

const { apps, leftOut } = await (await fetch('apps.json')).json();
const root = makeTree(apps);

// The map and the path below it

const map = new TreemapView(document.querySelector('#map'), kinds);
const path = document.querySelector('#path');

function showPath(cell) {
  const { folder, selection } = map.state;
  const node = cell?.node ?? selection ?? folder;
  const enclosing = withAncestors(folder).slice(1);
  const items = withAncestors(node).reverse().map((step) =>
    element('li', {}, enclosing.includes(step)
      ? element('button', { type: 'button', textContent: step.name, onclick: () => open(step) })
      : element('span', { textContent: step.name })));
  if (cell?.role === 'rest') items.push(element('li', {}, element('span', { textContent: 'Smaller ones' })));
  const share = node.parent?.parent ? `, ${percent(node.size / node.app.size)} of the app` : '';
  const size = cell?.role === 'rest' ? '' : formatSize(node.size) + share;
  path.replaceChildren(element('ol', {}, ...items), element('span', { textContent: size }));
}

function show(state, duration) {
  map.show(state, duration);
  if (map.renderer) showPath();
}

/** Goes into an app or back out of it. The address leads back to the app, so that it can be shared. */
function open(node, selection = null) {
  show({ folder: node, selection, isBright: node === root ? highlights[current] : null });
  history.replaceState(null, '', node === root ? location.pathname : `#${node.app.id}`);
  describe(node.app);
}

map.addEventListener('hover', ({ detail }) => showPath(detail));
map.addEventListener('open', ({ detail: { node } }) => {
  const steps = withAncestors(node);
  const next = steps[steps.indexOf(map.state.folder) - 1];
  if (next?.children) open(next, node === next ? null : node);
  else if (next) open(map.state.folder, node);
});
addEventListener('keydown', (event) => {
  const { folder } = map.state;
  if (event.key === 'Escape' && folder.parent) open(folder.parent, folder);
});

document.querySelector('#legend').append(...kinds.map((kind) => {
  const item = element('li', { textContent: kind.name });
  item.style.setProperty('--color', color(kind));
  return item;
}));

// Looking up an app

const found = element('p', { className: 'found', ariaLive: 'polite' });
const field = element('input', {
  type: 'search', id: 'app', placeholder: 'Slack', ariaLabel: 'Name of an app', autocomplete: 'off', spellcheck: false,
  oninput: () => {
    const text = field.value.trim().toLowerCase();
    if (!text) return open(root);
    const matches = apps.filter((app) => app.name.toLowerCase().includes(text));
    const best = matches.find((app) => app.name.toLowerCase().startsWith(text)) ?? matches[0];
    if (best) open(best.node);
    else found.textContent = 'Not among these 96.';
  },
});
field.setAttribute('list', 'names');
document.querySelector('#finder').append(
  field, element('datalist', { id: 'names' }, ...apps.map((app) => element('option', { value: app.name }))), found);

/** One sentence about an app, and a link to it. */
function describe(app) {
  if (!app) return found.replaceChildren('Look up an app to see what it’s made of.');
  let text = `${app.name} is ${formatSize(app.size)}`;
  if (app.isBrowser) text += ', and supposed to be a browser';
  else if (app.engineSize) text += `, and ${percent(app.engineSize / app.size)} of that is a browser`;
  else text += ' and doesn’t bring a browser';
  text += app.intelSize / app.size >= 0.01 ? `. ${percent(app.intelSize / app.size)} is for Intel Macs.` : '.';
  const copy = element('button', {
    type: 'button',
    textContent: 'Copy link',
    onclick: async () => {
      await navigator.clipboard.writeText(`${text} ${location.href}`);
      copy.textContent = 'Copied';
    },
  });
  found.replaceChildren(text, ' ', copy);
}

// Lists in the text

function openButton(app) {
  return element('button', { type: 'button', textContent: app.name, onclick: () => open(app.node) });
}

/** The apps in which something has the largest share, with a bar for each. */
function bars(place, kind, list, value, label) {
  const items = list.map((app) => {
    const item = element('li', {}, openButton(app), element('span', { textContent: label(app) }));
    item.style.setProperty('--share', `${100 * value(app)}%`);
    item.style.setProperty('--color', color(kinds[kind]));
    return item;
  });
  document.querySelector(place).append(element('ul', { className: 'bars' }, ...items));
}

const engineShare = (app) => app.engineSize / app.size;
const intelShare = (app) => app.intelSize / app.size;
const largestFirst = (value) => (a, b) => value(b) - value(a);
const named = (...ids) => ids.map((id) => apps.find((app) => app.id === id));

bars('#engines', ENGINE, apps.filter((app) => app.engineSize && !app.isBrowser).sort(largestFirst(engineShare)).slice(0, 7),
  engineShare, (app) => `${formatSize(app.engineSize)}, ${percent(engineShare(app))}`);
bars('#intel', INTEL, named('whatsapp', 'microsoft-teams', 'google-chrome', 'bitwarden', 'claude'),
  intelShare, (app) => `${formatSize(app.intelSize)}, ${percent(intelShare(app))}`);
const small = named('maccy', 'alt-tab', 'rectangle', 'alfred', 'transmission');
bars('#small', 3, small, (app) => app.size / 470e6, (app) => formatSize(app.size));

const cell = (tag, ...content) => element(tag, {}, ...content);
document.querySelector('#all').append(element('table', {},
  cell('thead', cell('tr', ...['App', 'Size', 'Browser engine', 'For Intel Macs'].map((title) => element('th', { scope: 'col', textContent: title })))),
  cell('tbody', ...apps.toSorted((a, b) => b.size - a.size).map((app) => cell('tr',
    element('th', { scope: 'row' }, element('a', { href: `#${app.id}`, textContent: app.name })),
    cell('td', formatSize(app.size)),
    cell('td', app.engineSize ? formatSize(app.engineSize) : '–'),
    cell('td', app.intelSize >= 1e6 ? formatSize(app.intelSize) : '–'))))));

document.querySelector('#left-out').textContent =
  `${leftOut.length} of the 100 are missing: ${leftOut.map(([name]) => name).join(', ')}. Discord’s download is only an installer, `
  + 'and the others couldn’t be downloaded or read completely.';

// What the map shows next to each part of the text

const isAddedEngine = ({ node }) => !node.app?.isBrowser && node.app?.engineSize > 0
  && withAncestors(node).some((step) => step.name === 'Browser engine');
const highlights = {
  everything: null,
  engine: isAddedEngine,
  intel: (cell) => cell.role === 'item' && cell.kind === INTEL,
  small: ({ node }) => small.includes(node.app),
};

let current = 'everything';

function enter(step) {
  if (step === current) return;
  current = step;
  show({ folder: root, isBright: highlights[step] });
}

const display = document.querySelector('.display');
let observer;
let line;

/** Finds out which part of the text is the current one, the same way as on the front page. */
function followText() {
  const covered = display.offsetHeight < innerHeight * 0.9 ? display.offsetHeight / innerHeight : 0;
  const newLine = Math.round(100 * (covered + (1 - covered) / 2));
  if (newLine === line) return;
  line = newLine;
  observer?.disconnect();
  observer = new IntersectionObserver(
    (entries) => entries.filter((entry) => entry.isIntersecting).forEach((entry) => enter(entry.target.dataset.step)),
    { rootMargin: `-${line}% 0px ${line - 100}% 0px` },
  );
  for (const step of document.querySelectorAll('[data-step]')) observer.observe(step);
}

/** Opens the app that the address names. */
function openFromAddress() {
  const app = apps.find((app) => `#${app.id}` === location.hash);
  if (app) scrollTo({ top: 0 });
  open(app?.node ?? root);
}

openFromAddress();
addEventListener('hashchange', openFromAddress);
followText();
addEventListener('resize', followText);
