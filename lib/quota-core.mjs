// Pure functions: window normalization, colors, time formatting, staleness.
// No I/O, so they can be covered by node --test.

export const COLORS = {
  green: '52,199,89,255',
  yellow: '255,204,0,255',
  orange: '255,149,0,255',
  red: '255,59,48,255',
  grey: '142,142,147,255',
};

// Window labels by duration (minutes). A window is identified by its duration, not its position.
export function windowLabel(minutes) {
  if (minutes == null || !Number.isFinite(minutes)) return '?';
  if (minutes === 300) return '5h';
  if (minutes === 10080) return '7d';
  if (minutes % 1440 === 0) return `${minutes / 1440}d`;
  if (minutes % 60 === 0) return `${minutes / 60}h`;
  return `${minutes}m`;
}

const clampPct = (x) => Math.max(0, Math.min(100, x));

function makeWindow({ id, label, minutes, usedPercent, resetsAt, scope = null }) {
  if (usedPercent == null || !Number.isFinite(Number(usedPercent))) return null;
  const used = clampPct(Number(usedPercent));
  return {
    id,
    label: label ?? windowLabel(minutes),
    minutes: minutes ?? null,
    scope,
    usedPercent: used,
    remainingPercent: Math.round((100 - used) * 10) / 10,
    resetsAt: resetsAt ?? null, // ISO 8601 or null
  };
}

const unixToIso = (s) => (s == null || !Number.isFinite(Number(s)) ? null : new Date(Number(s) * 1000).toISOString());
const isoOrNull = (s) => {
  if (!s) return null;
  const t = Date.parse(s);
  return Number.isNaN(t) ? null : new Date(t).toISOString();
};

// ---- Codex: account/rateLimits/read response from codex app-server ----
export function normalizeCodex(resp) {
  if (!resp || typeof resp !== 'object') return { windows: [], plan: null };
  const buckets = resp.rateLimitsByLimitId && Object.keys(resp.rateLimitsByLimitId).length
    ? Object.entries(resp.rateLimitsByLimitId)
    : resp.rateLimits ? [[resp.rateLimits.limitId ?? 'codex', resp.rateLimits]] : [];
  const windows = [];
  let plan = null;
  for (const [limitId, b] of buckets) {
    if (!b) continue;
    plan ??= b.planType ?? null;
    const scope = limitId && limitId !== 'codex' ? (b.limitName || limitId) : null;
    for (const slot of ['primary', 'secondary']) {
      const w = b[slot];
      if (!w) continue;
      const minutes = w.windowDurationMins ?? null;
      const base = windowLabel(minutes);
      const win = makeWindow({
        id: `${limitId}:${minutes ?? slot}`,
        label: scope ? `${scope} ${base}` : base,
        minutes,
        usedPercent: w.usedPercent,
        resetsAt: unixToIso(w.resetsAt),
        scope,
      });
      if (win) windows.push(win);
    }
  }
  return { windows: sortWindows(dedupe(windows)), plan };
}

// ---- Claude: GET /api/oauth/usage response ----
// Known shapes: { five_hour: {utilization, resets_at}, seven_day: {...}, seven_day_opus: {...}, ... }
// and possibly { limits: [{ kind, utilization, resets_at, scope: { model: { display_name } } }] }.
const CLAUDE_KEY_MINUTES = { five_hour: 300, seven_day: 10080 };

// rate_limits from the Claude Code status line: used_percentage 0..100, resets_at in Unix seconds.
export function claudeStatuslineToUsage(rl) {
  const out = {};
  for (const key of ['five_hour', 'seven_day']) {
    const w = rl?.[key];
    if (!w || typeof w.used_percentage !== 'number') continue;
    out[key] = {
      utilization: w.used_percentage,
      resets_at: typeof w.resets_at === 'number' ? new Date(w.resets_at * 1000).toISOString() : null,
    };
  }
  return out;
}

export function normalizeClaude(resp) {
  if (!resp || typeof resp !== 'object') return { windows: [] };
  const windows = [];
  for (const [key, v] of Object.entries(resp)) {
    if (!v || typeof v !== 'object' || Array.isArray(v)) continue;
    if (!('utilization' in v)) continue;
    let minutes = CLAUDE_KEY_MINUTES[key] ?? null;
    let scope = null;
    const m = key.match(/^(five_hour|seven_day)_(.+)$/);
    if (m) { minutes = CLAUDE_KEY_MINUTES[m[1]]; scope = m[2]; }
    if (minutes == null && !m) {
      // Unknown key with utilization: keep it so the limit isn't lost.
      scope = key;
    }
    const win = makeWindow({
      id: `claude:${key}`,
      label: scope ? `${prettyScope(scope)} ${windowLabel(minutes)}`.trim() : windowLabel(minutes),
      minutes,
      usedPercent: v.utilization,
      resetsAt: isoOrNull(v.resets_at),
      scope,
    });
    if (win) windows.push(win);
  }
  if (Array.isArray(resp.limits)) {
    for (const [i, l] of resp.limits.entries()) {
      if (!l || typeof l !== 'object') continue;
      const used = l.utilization ?? l.used_percentage ?? l.usedPercent;
      const minutes = l.window_minutes ?? l.windowMinutes
        ?? (/(session|five_hour|5h)/i.test(l.kind ?? '') ? 300 : /(week|seven_day|7d)/i.test(l.kind ?? '') ? 10080 : null);
      const model = l.scope?.model?.display_name ?? l.scope?.model?.name ?? null;
      const win = makeWindow({
        id: `claude:limits:${l.kind ?? i}:${model ?? ''}`,
        label: model ? `${model} ${windowLabel(minutes)}` : windowLabel(minutes),
        minutes,
        usedPercent: used,
        resetsAt: isoOrNull(l.resets_at ?? l.resetsAt),
        scope: model,
      });
      if (win) windows.push(win);
    }
  }
  return { windows: sortWindows(dedupe(windows)) };
}

function prettyScope(s) {
  return String(s).replace(/_/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
}

// ---- Antigravity: `agy usage --json` response ----
// Shape: { status: "SUCCESS", command: { name: "usage", data: { groups: [{ name, buckets: [{ id, window, remaining_fraction, reset_time }] }] } } }
// Only the Gemini Models group is tracked (compact 5h and 7d windows matching Codex and Claude).
function parseWindowMinutes(win, fallbackText = '') {
  const s = `${win ?? ''} ${fallbackText ?? ''}`;
  if (/\b5h\b|five.?hour/i.test(s)) return 300;
  if (/\b(weekly|7d)\b|seven.?day/i.test(s)) return 10080;
  if (/\b(daily|1d|24h)\b/i.test(s)) return 1440;
  const m = String(win ?? '').match(/^(\d+)\s*([dhm])$/i);
  if (m) {
    const n = Number(m[1]);
    const u = m[2].toLowerCase();
    return u === 'd' ? n * 1440 : u === 'h' ? n * 60 : n;
  }
  return null;
}

export function normalizeAntigravity(resp) {
  if (!resp || typeof resp !== 'object') return { windows: [] };
  if (resp.status && resp.status !== 'SUCCESS') return { windows: [] };
  const data = resp.command?.data ?? resp;
  const groups = Array.isArray(data?.groups) ? data.groups : [];
  const gemini = groups.find((g) => /gemini/i.test(g?.name ?? '')
    || (Array.isArray(g?.buckets) && g.buckets.some((b) => /^gemini\b/i.test(b?.id ?? ''))));
  if (!gemini || !Array.isArray(gemini.buckets)) return { windows: [] };
  const windows = [];
  for (const [i, b] of gemini.buckets.entries()) {
    if (!b || typeof b !== 'object') continue;
    const rawFrac = b.remaining_fraction ?? b.remainingFraction;
    if (rawFrac == null || !Number.isFinite(Number(rawFrac))) continue;
    const frac = Math.max(0, Math.min(1, Number(rawFrac)));
    const usedPercent = Math.round((1 - frac) * 1000) / 10;
    const minutes = parseWindowMinutes(b.window, `${b.id ?? ''} ${b.name ?? ''}`);
    const win = makeWindow({
      id: `antigravity:${b.id ?? minutes ?? i}`,
      minutes,
      usedPercent,
      resetsAt: isoOrNull(b.reset_time ?? b.resetTime ?? b.resetsAt),
    });
    if (win) windows.push(win);
  }
  return { windows: sortWindows(dedupe(windows)) };
}

// ---- CodexBar: usage.primary|secondary|tertiary ----
export function normalizeCodexBar(entry) {
  const u = entry?.usage ?? entry;
  if (!u || typeof u !== 'object') return { windows: [] };
  const windows = [];
  for (const slot of ['primary', 'secondary', 'tertiary']) {
    const w = u[slot];
    if (!w) continue;
    const minutes = w.windowMinutes ?? null;
    const win = makeWindow({ id: `codexbar:${slot}:${minutes}`, minutes, usedPercent: w.usedPercent, resetsAt: isoOrNull(w.resetsAt) });
    if (win) windows.push(win);
  }
  return { windows: sortWindows(dedupe(windows)) };
}

function dedupe(ws) {
  const seen = new Set();
  return ws.filter((w) => (seen.has(w.id) ? false : (seen.add(w.id), true)));
}

// General windows (no scope) first, then by duration.
export function sortWindows(ws) {
  return [...ws].sort((a, b) => (a.scope ? 1 : 0) - (b.scope ? 1 : 0) || (a.minutes ?? 1e12) - (b.minutes ?? 1e12));
}

// ---- Color ----
export function colorFor(remainingPercent) {
  if (remainingPercent == null || !Number.isFinite(remainingPercent)) return 'grey';
  if (remainingPercent > 60) return 'green';
  if (remainingPercent >= 30) return 'yellow';
  if (remainingPercent >= 10) return 'orange';
  return 'red';
}

// ---- Time until reset ----
export function formatDuration(ms) {
  if (ms == null || !Number.isFinite(ms)) return '—';
  if (ms <= 0) return '0m';
  const totalMin = Math.ceil(ms / 60000);
  const d = Math.floor(totalMin / 1440);
  const h = Math.floor((totalMin % 1440) / 60);
  const m = totalMin % 60;
  if (d > 0) return h ? `${d}d${h}h` : `${d}d`;
  if (h > 0) return m ? `${h}h${String(m).padStart(2, '0')}` : `${h}h`;
  return `${m}m`;
}

export function timeToReset(win, now = Date.now()) {
  if (!win?.resetsAt) return null;
  return Date.parse(win.resetsAt) - now;
}

// ---- Staleness ----
// A provider is stale if its data is older than staleAfterMs or the last poll failed.
export function providerState(p, now = Date.now(), staleAfterMs = 30 * 60_000) {
  if (!p || !p.windows || p.windows.length === 0) return { stale: true, reason: p?.error ?? 'no_data' };
  const age = now - Date.parse(p.fetchedAt ?? 0);
  if (!Number.isFinite(age) || age > staleAfterMs) return { stale: true, reason: 'old' };
  // A one-off error with fresh data is no reason to gray out the tile: show the last value.
  return { stale: false, reason: null };
}

// A window whose resetsAt has passed: the percentage is no longer current.
export function windowExpired(win, now = Date.now()) {
  const t = timeToReset(win, now);
  return t != null && t <= 0;
}

// ---- Tile for BTT ----
export function renderTile(name, p, { now = Date.now(), staleAfterMs } = {}) {
  const st = providerState(p, now, staleAfterMs);
  const wins = p?.windows ?? [];
  if (wins.length === 0) {
    return { text: `${name} N/A`, font_color: COLORS.grey, background_color: '0,0,0,255' };
  }
  let worst = null;
  const parts = wins.map((w) => {
    const expired = windowExpired(w, now);
    const mark = st.stale || expired ? '~' : '';
    const t = expired ? '—' : formatDuration(timeToReset(w, now));
    if (!expired && (worst == null || w.remainingPercent < worst)) worst = w.remainingPercent;
    return `${w.label} ${mark}${Math.round(w.remainingPercent)}% ${t}`;
  });
  const color = st.stale ? 'grey' : colorFor(worst);
  return {
    text: `${name}  ${parts.join('  ')}`,
    font_color: COLORS[color],
    background_color: '0,0,0,255',
    color, // for debugging; BTT ignores extra keys
  };
}

// ---- Pause after 429 ----
export const MIN_INTERVAL_MS = 5 * 60_000;
export const MAX_BACKOFF_MS = 60 * 60_000;

export function nextBackoff(prevDelayMs, retryAfterSec) {
  const doubled = prevDelayMs ? Math.min(prevDelayMs * 2, MAX_BACKOFF_MS) : MIN_INTERVAL_MS;
  const ra = Number(retryAfterSec) > 0 ? Math.min(Number(retryAfterSec) * 1000, MAX_BACKOFF_MS) : 0;
  return Math.max(doubled, ra);
}

export function mayRequest(state, now = Date.now()) {
  if (!state) return true;
  if (state.backoffUntil && now < Date.parse(state.backoffUntil)) return false;
  // 15 s of slack: otherwise a daemon with an interval of exactly 300 s would skip every other cycle.
  if (state.lastAttemptAt && now - Date.parse(state.lastAttemptAt) < MIN_INTERVAL_MS - 15_000) return false;
  return true;
}
