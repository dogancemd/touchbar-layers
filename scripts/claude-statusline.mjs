#!/usr/bin/env node
// Claude Code status line. Claude Code passes JSON here on stdin.
// We take only rate_limits (percentages and reset times) and write them to the Touch Bar Layers cache.
// Nothing about the account, tokens, or conversations is saved. No dependencies.
import { promises as fs } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const DIR = path.join(os.homedir(), 'Library/Caches/touchbar-layers');
const FILE = path.join(DIR, 'claude-statusline.json');

let raw = '';
for await (const chunk of process.stdin) raw += chunk;
let input = {};
try { input = JSON.parse(raw); } catch {}

const rl = input?.rate_limits;
const pick = (w) => (w && typeof w.used_percentage === 'number'
  ? { used_percentage: w.used_percentage, resets_at: typeof w.resets_at === 'number' ? w.resets_at : null }
  : undefined);
const limits = rl && typeof rl === 'object' ? { five_hour: pick(rl.five_hour), seven_day: pick(rl.seven_day) } : null;

if (limits && (limits.five_hour || limits.seven_day)) {
  try {
    await fs.mkdir(DIR, { recursive: true });
    const tmp = `${FILE}.${process.pid}.tmp`;
    await fs.writeFile(tmp, JSON.stringify({ capturedAt: new Date().toISOString(), rate_limits: limits }), { mode: 0o600 });
    await fs.rename(tmp, FILE);
  } catch {}
}

const left = (w) => (w ? `${Math.max(0, Math.round(100 - w.used_percentage))}%` : '—');
const model = input?.model?.display_name ?? 'Claude';
process.stdout.write(limits ? `${model} · 5h ${left(limits.five_hour)} · week ${left(limits.seven_day)}` : model);
