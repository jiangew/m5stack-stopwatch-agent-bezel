// Read-only execution of the inspected host's REAL registration implementation.
// Only snapshot publication is a test double; no host boot, storage or DOM runs.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';
import vm from 'node:vm';

export function loadHostShortcuts(modules) {
  const path = resolve(modules, '@deepseek-ai/dsh-client-shortcuts/lib/client.js');
  const source = readFileSync(path, 'utf8');
  const start = source.indexOf('const keyNames');
  const classStart = source.indexOf('var ShortcutRegistry=class');
  if (start < 0 || classStart < start) {
    throw new Error('Unsupported inspected shortcut source structure; inspect the new host before testing.');
  }
  // The 0.2.2-rc.5 bundle is minified: brace-balance the registry class body
  // to find its end; the slice keeps the policy, binding helpers and registry
  // together so they run as they do inside the host.
  let depth = 0, j = classStart, end = -1, inString = null, escaped = false;
  while (j < source.length) {
    const c = source[j];
    if (inString) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === inString) inString = null;
    } else if (c === '"' || c === "'" || c === '`') {
      inString = c;
    } else if (c === '{') {
      depth += 1;
    } else if (c === '}') {
      depth -= 1;
      if (depth === 0) { end = j; break; }
    }
    j += 1;
  }
  if (end < 0) {
    throw new Error('Unsupported inspected shortcut source structure; inspect the new host before testing.');
  }
  const slice = source.slice(start, end + 1);
  const store = { createSnapshotStore(initial) {
    let value = initial;
    return { getSnapshot: () => value, set: next => { value = next; }, subscribe: () => () => {} };
  } };
  const host = vm.runInNewContext(`(() => { ${slice}\n return { ShortcutRegistry, bindingIssue, normalizeBinding, keyNames }; })()`, {
    _deepseek_ai_dsh_client_store: store,
  }, { filename: 'inspected-host-shortcut-registry.js', timeout: 1000 });
  return {
    ...host, source: slice, sha256: createHash('sha256').update(slice).digest('hex'),
    createRegistry(runtime, platform) {
      return new host.ShortcutRegistry(runtime, platform, {
        revision: 'contract-test', sequence: 0, document: { schemaVersion: 1, profiles: {} },
        status: 'ready', error: null, usingDefaults: true,
      });
    },
  };
}
