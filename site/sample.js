// The files on the sample Mac. All of them are made up, and none of them exist anywhere but in this list.

/** A path in which # stands for a number, how many of these there are, and the smallest and largest size in MB. */
const files = [
  ['Movies/Wedding/Film final.mov', 1, 11800],
  ['Movies/Wedding/Film final 2.mov', 1, 10900],
  ['Movies/Wedding/Film final really.mov', 1, 12600],
  ['Movies/Wedding/Camera ##.mov', 28, 140, 2300],
  ['Movies/Norway/Day #.mov', 7, 1600, 6200],
  ['Movies/Norway/Drone ##.mp4', 34, 90, 1500],
  ['Movies/Screen Recordings/Recording ###.mov', 130, 9, 520],
  ['Movies/Short Film.fcpbundle/Original Media/Take ##.mov', 9, 700, 1100],

  ['Pictures/Photos Library.photoslibrary/originals/IMG_####.heic', 200, 20, 80],
  ['Pictures/RAW/Winter/DSC_####.dng', 460, 19, 46],
  ['Pictures/RAW/Spring/DSC_####.dng', 260, 19, 46],
  ['Pictures/RAW/Summer/DSC_####.dng', 640, 19, 46],
  ['Pictures/Edits/Edit ##.psd', 30, 80, 1300],
  ['Pictures/Prints/Poster ##.tiff', 14, 180, 760],
  ['Pictures/For the web/Photo ###.jpg', 260, 1, 26],

  ['Applications/Racing Game.app/Contents/Resources/Tracks.pak', 1, 14300],
  ['Applications/Photo Editor.app/Contents/MacOS/Photo Editor', 1, 4600],
  ['Applications/Studio.app/Contents/MacOS/Studio', 1, 3300],
  ['Applications/Office Suite.app/Contents/MacOS/Office Suite', 1, 2400],
  ['Applications/Chat.app/Contents/MacOS/Chat', 1, 1100],
  ['Applications/Other Chat.app/Contents/MacOS/Other Chat', 1, 1250],
  ['Applications/Work Chat.app/Contents/MacOS/Work Chat', 1, 1350],
  ['Applications/Browser.app/Contents/MacOS/Browser', 1, 1500],
  ['Applications/Other Browser.app/Contents/MacOS/Other Browser', 1, 980],
  ['Applications/Notebook.app/Contents/MacOS/Notebook', 1, 420],

  ['Projects/Virtual Machines/Linux.utm/Data/disk.qcow2', 1, 13200],
  ['Projects/Models/assistant-7b.gguf', 1, 7700],
  ['Projects/Models/checkpoint-#.safetensors', 3, 1300, 2600],
  ['Projects/Weather/.build/Module ###.o', 210, 5, 60],
  ['Projects/Weather/Sources/File ###.swift', 90, 0.01, 0.2],
  ['Projects/Website/node_modules/package-####/index.js', 1600, 0.05, 4],
  ['Projects/Website/public/photo-##.webp', 60, 2, 24],
  ['Projects/Website/backup.sql', 1, 860],

  ['Library/Messages/Attachments/IMG_####.heic', 170, 3, 26],
  ['Library/Messages/Attachments/Video ###.mov', 80, 14, 210],
  ['Library/Messages/Attachments/Voice ###.m4a', 90, 3, 30],
  ['Library/Messages/Attachments/Document ##.pdf', 40, 4, 70],
  ['Library/Application Support/Podcasts/Episode ###.mp3', 90, 28, 130],
  ['Library/Application Support/Maps/Region ##.pack', 60, 20, 330],
  ['Library/Application Support/Chess/Endgames.db', 1, 3100],
  ['Library/Application Support/Updates/Update ##.zip', 9, 90, 900],
  ['Library/Caches/Browser/f_######', 220, 4, 60],
  ['Library/Caches/Maps/Tiles ##.db', 50, 10, 180],
  ['Library/Caches/Studio/Preview ###.png', 150, 4, 40],
  ['Library/Caches/Build/Bundle ##.js', 60, 6, 60],
  ['Library/Mail/Messages/####.emlx', 700, 0.1, 14],
  ['Library/Mail/Attachments/File ##.pdf', 60, 5, 90],
  ['Library/Fonts/Font ##.otf', 70, 3, 24],

  ['Downloads/Old Phone Backup.tar', 1, 11200],
  ['Downloads/Installer.dmg', 1, 4700],
  ['Downloads/Installer (1).dmg', 1, 4700],
  ['Downloads/Definitely keep.zip', 1, 3600],
  ['Downloads/Lecture ##.mp4', 8, 260, 940],
  ['Downloads/Fonts ##.zip', 14, 30, 400],
  ['Downloads/Census.csv', 1, 1250],
  ['Downloads/Paper ###.pdf', 60, 1, 60],
  ['Downloads/untitled', 1, 640],

  ['Music/Band/Rehearsal ##.wav', 18, 260, 980],
  ['Music/Band/Demo final.logicx/Media/Vocals.aif', 1, 2900],
  ['Music/Albums/Northern Lights/Track ##.flac', 14, 24, 72],
  ['Music/Albums/Late Summer/Track ##.flac', 12, 24, 72],
  ['Music/Albums/Tape Hiss/Track ##.flac', 11, 24, 72],
  ['Music/Albums/Slow Trains/Track ##.flac', 16, 24, 72],
  ['Music/Albums/Kitchen Radio/Track ##.flac', 13, 24, 72],
  ['Music/Audiobooks/Part ##.m4b', 24, 40, 260],

  ['Documents/Scans/Box ##.pdf', 30, 40, 420],
  ['Documents/Thesis/Thesis final.pdf', 1, 480],
  ['Documents/Thesis/Thesis final corrected.pdf', 1, 510],
  ['Documents/Talks/Talk ##.key', 14, 60, 820],
  ['Documents/Books/Book ###.epub', 90, 2, 60],
  ['Documents/Backup 2019.zip', 1, 2700],
];

/** Kinds in the order of the app's list. */
export const kinds = [
  { name: 'Video', extensions: 'mov mp4 fcpbundle', light: 0xf85c75, dark: 0xe37783 },
  { name: 'Images', extensions: 'jpg png webp heic dng psd tiff photoslibrary', light: 0xe1ad21, dark: 0xc29600 },
  { name: 'Audio', extensions: 'mp3 m4a m4b wav aif flac logicx', light: 0x97016b, dark: 0xa22269 },
  { name: 'Documents', extensions: 'pdf key csv epub emlx otf', light: 0x3e90ff, dark: 0x0486f3 },
  { name: 'Apps & System', extensions: 'app o', light: 0x443dbb, dark: 0x6b42c1 },
  { name: 'Archives', extensions: 'zip dmg tar qcow2 utm', light: 0x7f5200, dark: 0x8a4e00 },
  { name: 'Code', extensions: 'js swift sql', light: 0x329700, dark: 0x548841 },
  { name: 'Data', extensions: 'db pack gguf safetensors', light: 0x38cfc4, dark: 0x16b1b6 },
  { name: 'Other', extensions: '', light: 0x979aa1, dark: 0x73767d },
];

/** These folders look like a single file, the way they do in Finder. */
const packages = /\.(app|fcpbundle|photoslibrary|utm|logicx)$/;

function kind(name) {
  const extension = /\.([^.]+)$/.exec(name)?.[1];
  const found = kinds.findIndex((kind) => kind.extensions.split(' ').includes(extension));
  return found < 0 ? kinds.length - 1 : found;
}

/** Always gives the same numbers, so that the sample Mac is the same for everyone. */
function randomNumbers(seed) {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
  };
}

/** Every file as [path, size in bytes]. */
export function listFiles() {
  const random = randomNumbers(4);
  return files.flatMap(([pattern, count, smallest, largest]) =>
    Array.from({ length: count }, (_, index) => {
      const path = pattern.replace(/#+/g, (digits) => String(index + 1).padStart(digits.length, '0'));
      // Small files are more common than large ones, like on a real disk.
      const megabytes = largest ? smallest * (largest / smallest) ** random() : smallest;
      return [path, Math.round(megabytes * 1e6)];
    })
  );
}

/** The sample Mac as a tree. A package has no children, because it's shown as one file. */
export function makeSample() {
  const makeNode = (name, parent) => ({ name, parent, children: null, bytes: 0, files: 0, size: 0, count: 0, kind: 0 });
  const root = makeNode('Sample Mac', null);
  root.children = [];
  const folders = new Map([['', root]]);

  function folder(path) {
    if (folders.has(path)) return folders.get(path);
    const slash = path.lastIndexOf('/');
    const parent = folder(slash < 0 ? '' : path.slice(0, slash));
    // Everything inside of a package counts towards the package.
    if (!parent.children) return parent;
    const node = makeNode(path.slice(slash + 1), parent);
    parent.children.push(node);
    folders.set(path, node);
    if (packages.test(node.name)) node.kind = kind(node.name);
    else node.children = [];
    return node;
  }

  for (const [path, bytes] of listFiles()) {
    const slash = path.lastIndexOf('/');
    let node = folder(path.slice(0, slash));
    if (node.children) {
      const file = makeNode(path.slice(slash + 1), node);
      file.kind = kind(file.name);
      node.children.push(file);
      node = file;
    }
    node.bytes += bytes;
    node.files += 1;
  }
  measure(root, () => true);
  return root;
}

/**
 * Adds up what's in each folder and puts the largest things first.
 *
 * @param isThere Tells for a file whether it counts. Files can be in the Trash, or a scan may not have found them yet.
 */
export function measure(folder, isThere) {
  folder.size = 0;
  folder.count = 0;
  for (const node of folder.children) {
    if (node.children) {
      measure(node, isThere);
    } else {
      [node.size, node.count] = isThere(node) ? [node.bytes, node.files] : [0, 0];
    }
    folder.size += node.size;
    folder.count += node.count;
  }
  folder.children.sort((a, b) => b.size - a.size);
  // A folder has the colour of the largest thing in it.
  folder.kind = folder.children[0]?.kind ?? 0;
}

/** Calls `visit` for every file in a folder. */
export function eachFile(folder, visit) {
  for (const node of folder.children) node.children ? eachFile(node, visit) : visit(node);
}
