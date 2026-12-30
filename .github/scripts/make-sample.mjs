// Temporary. Creates the files on the website's sample Mac as sparse files, which take up no space.
import fs from 'node:fs';
import path from 'node:path';
import { listFiles } from '../../site/sample.js';

for (const [name, size] of listFiles()) {
  const file = path.join(process.argv[2], name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, '');
  fs.truncateSync(file, size);
}
