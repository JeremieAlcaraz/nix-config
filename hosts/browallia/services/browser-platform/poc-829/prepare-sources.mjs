// Downloads source only into this POC's ignored .sources directory.
// Does not run upstream scripts, install packages, launch browsers or register hosts.
import { readFile, mkdir, lstat } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
const base = fileURLToPath(new URL('.', import.meta.url));
const lock = JSON.parse(await readFile(join(base, 'sources.lock.json'), 'utf8'));
const cache = join(base, '.sources');
try { if ((await lstat(cache)).isSymbolicLink()) throw Error('Refusing symlink cache'); }
catch (e) { if (e.code !== 'ENOENT') throw e; }
await mkdir(cache, { recursive: true, mode: 0o700 });
const git = (args, cwd) => execFileSync('git', args, { cwd, encoding: 'utf8', env: { ...process.env, GIT_TERMINAL_PROMPT: '0' } }).trim();
for (const name of ['panerelay', 'agent-browser']) {
  const spec = lock[name]; const dest = join(cache, name);
  let exists = true;
  try { if ((await lstat(dest)).isSymbolicLink()) throw Error('Refusing symlink checkout'); }
  catch (e) { if (e.code !== 'ENOENT') throw e; exists = false; }
  if (!exists) git(['-c', 'credential.helper=', 'clone', '--depth', '1', '--branch', spec.tag, spec.repository, dest], base);
  if (git(['rev-parse', 'HEAD'], dest) !== spec.commit) throw Error(`${name}: wrong commit; refusing overwrite`);
  if (git(['status', '--porcelain'], dest)) throw Error(`${name}: dirty source; refusing overwrite`);
  for (const [path, expected] of Object.entries(spec.files)) {
    const actual = createHash('sha256').update(await readFile(join(dest, path))).digest('hex');
    if (actual !== expected) throw Error(`${name}/${path}: checksum mismatch`);
  }
  console.log(`${name}: verified ${spec.commit}`);
}
