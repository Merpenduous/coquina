// Public-repo guard for .github/workflows (docs/CI.md, "Public repo"). Fails when a workflow:
//   - runs a job anywhere but a GitHub-hosted runner (no self-hosted, no runner chosen by a variable),
//   - uses a third-party action by tag or branch instead of a full 40-character commit SHA,
//   - triggers on pull_request_target (fork code with this repo's secrets).
// Line-based on purpose (no dependencies). Run: node tools/check-workflows.mjs
import { readdirSync, readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = join(dirname(fileURLToPath(import.meta.url)), '..', '.github', 'workflows');
const HOSTED = /^(ubuntu|windows|macos)-[0-9a-z.-]+$/;
const PINNED = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_./-]+@[0-9a-f]{40}$/;
const problems = [];

for (const name of readdirSync(dir).filter((f) => /\.ya?ml$/.test(f)).sort()) {
  const lines = readFileSync(join(dir, name), 'utf8').split(/\r?\n/);
  lines.forEach((raw, i) => {
    const at = `${name}:${i + 1}`;
    const line = raw.replace(/\s+#.*$/, '').trim();
    if (line.startsWith('#')) return;
    let m;
    if ((m = /^runs-on:\s*(.+)$/.exec(line))) {
      const v = m[1].trim().replace(/^['"]|['"]$/g, '');
      if (!HOSTED.test(v)) problems.push(`${at}: runs-on must be a GitHub-hosted runner such as ubuntu-latest, not "${m[1].trim()}"`);
    }
    if ((m = /^(?:-\s*)?uses:\s*(\S+)/.exec(line))) {
      const v = m[1].replace(/^['"]|['"]$/g, '');
      if (v.startsWith('./')) return;
      if (!PINNED.test(v)) problems.push(`${at}: pin "${v}" to a full commit SHA with the version in a comment (docs/CI.md)`);
    }
    if (/\bpull_request_target\b/.test(line)) problems.push(`${at}: pull_request_target is not allowed in this public repo`);
  });
}

if (problems.length) {
  console.error(problems.join('\n'));
  process.exit(1);
}
console.log('workflows ok');
