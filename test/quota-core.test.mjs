import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  windowLabel, normalizeCodex, normalizeClaude, normalizeAntigravity, normalizeCodexBar, colorFor,
  formatDuration, providerState, windowExpired, renderTile, nextBackoff, mayRequest,
  MIN_INTERVAL_MS, MAX_BACKOFF_MS,
} from '../lib/quota-core.mjs';

const NOW = Date.parse('2026-12-08T16:00:00Z');

test('window labels by duration', () => {
  assert.equal(windowLabel(300), '5h');
  assert.equal(windowLabel(10080), '7d');
  assert.equal(windowLabel(1440), '1d');
  assert.equal(windowLabel(120), '2h');
  assert.equal(windowLabel(null), '?');
});

test('Codex: real sample from this Mac (weekly window only)', () => {
  const sample = JSON.parse(readFileSync(new URL('../docs/samples/codex-app-server.sanitized.json', import.meta.url)));
  const { windows, plan } = normalizeCodex(sample);
  assert.equal(windows.length, 1);
  assert.equal(windows[0].label, '7d');
  assert.equal(windows[0].remainingPercent, 24);
  assert.equal(plan, 'plus');
  assert.match(windows[0].resetsAt, /^\d{4}-\d\d-\d\dT/);
});

test('Codex: windows are identified by duration, not position', () => {
  const r = normalizeCodex({ rateLimits: { limitId: 'codex', primary: { usedPercent: 90, windowDurationMins: 10080, resetsAt: 1 }, secondary: { usedPercent: 10, windowDurationMins: 300, resetsAt: 2 } } });
  assert.deepEqual(r.windows.map((w) => w.label), ['5h', '7d']);
  assert.equal(r.windows[0].remainingPercent, 90);
});

test('Codex: multiple buckets, rateLimitsByLimitId takes priority', () => {
  const r = normalizeCodex({
    rateLimits: { limitId: 'codex', primary: { usedPercent: 1, windowDurationMins: 300 } },
    rateLimitsByLimitId: {
      codex: { limitId: 'codex', primary: { usedPercent: 20, windowDurationMins: 300 } },
      spark: { limitId: 'spark', limitName: 'Spark', primary: { usedPercent: 50, windowDurationMins: 10080 } },
    },
  });
  assert.deepEqual(r.windows.map((w) => w.label), ['5h', 'Spark 7d']);
});

test('Codex: an empty or broken response yields no windows', () => {
  assert.deepEqual(normalizeCodex(null).windows, []);
  assert.deepEqual(normalizeCodex({ rateLimits: { primary: null, secondary: null } }).windows, []);
  assert.deepEqual(normalizeCodex({ rateLimits: { primary: { windowDurationMins: 300 } } }).windows, []);
});

test('Claude: classic shape with a per-model limit', () => {
  const r = normalizeClaude({
    five_hour: { utilization: 12.5, resets_at: '2026-12-08T18:00:00+00:00' },
    seven_day: { utilization: 40, resets_at: '2026-12-12T00:00:00Z' },
    seven_day_opus: { utilization: 70, resets_at: '2026-12-12T00:00:00Z' },
    seven_day_sonnet: null,
    extra_usage: { is_enabled: false },
  });
  assert.deepEqual(r.windows.map((w) => w.label), ['5h', '7d', 'Opus 7d']);
  assert.equal(r.windows[0].remainingPercent, 87.5);
  assert.equal(r.windows[0].resetsAt, '2026-12-08T18:00:00.000Z');
});

test('Claude: null utilization is skipped, not turned into 100%', () => {
  const r = normalizeClaude({ five_hour: { utilization: null, resets_at: null }, seven_day: { utilization: 5, resets_at: null } });
  assert.deepEqual(r.windows.map((w) => w.label), ['7d']);
});

test('Claude: shape with a limits array', () => {
  const r = normalizeClaude({ limits: [
    { kind: 'session', utilization: 30, resets_at: '2026-12-08T20:00:00Z' },
    { kind: 'weekly_scoped', utilization: 55, resets_at: '2026-12-10T00:00:00Z', scope: { model: { display_name: 'Fable' } } },
  ] });
  assert.deepEqual(r.windows.map((w) => w.label), ['5h', 'Fable 7d']);
});

test('CodexBar: windows by windowMinutes, missing ones omitted', () => {
  const r = normalizeCodexBar({ provider: 'codex', usage: { primary: { usedPercent: 25, windowMinutes: 300, resetsAt: '2026-12-08T18:00:00Z' }, tertiary: { usedPercent: 60, windowMinutes: 10080 } } });
  assert.deepEqual(r.windows.map((w) => [w.label, w.remainingPercent]), [['5h', 75], ['7d', 40]]);
});

test('colors by threshold', () => {
  assert.equal(colorFor(100), 'green');
  assert.equal(colorFor(61), 'green');
  assert.equal(colorFor(60), 'yellow');
  assert.equal(colorFor(30), 'yellow');
  assert.equal(colorFor(29.9), 'orange');
  assert.equal(colorFor(10), 'orange');
  assert.equal(colorFor(9.9), 'red');
  assert.equal(colorFor(0), 'red');
  assert.equal(colorFor(null), 'grey');
});

test('time-until-reset formatting', () => {
  assert.equal(formatDuration(45 * 60_000), '45m');
  assert.equal(formatDuration(30_000), '1m');
  assert.equal(formatDuration(3 * 3600_000 + 5 * 60_000), '3h05');
  assert.equal(formatDuration(2 * 3600_000), '2h');
  assert.equal(formatDuration(2 * 86400_000 + 3 * 3600_000), '2d3h');
  assert.equal(formatDuration(0), '0m');
  assert.equal(formatDuration(-5), '0m');
  assert.equal(formatDuration(null), '—');
});

const fresh = (over = {}) => ({ fetchedAt: new Date(NOW - 60_000).toISOString(), error: null,
  windows: [{ id: 'a', label: '5h', minutes: 300, usedPercent: 20, remainingPercent: 80, resetsAt: new Date(NOW + 2 * 3600_000).toISOString() },
            { id: 'b', label: '7d', minutes: 10080, usedPercent: 85, remainingPercent: 15, resetsAt: new Date(NOW + 3 * 86400_000).toISOString() }], ...over });

test('staleness: fresh, old, errored, no data', () => {
  assert.equal(providerState(fresh(), NOW).stale, false);
  assert.equal(providerState(fresh({ fetchedAt: new Date(NOW - 31 * 60_000).toISOString() }), NOW).stale, true);
  assert.equal(providerState(fresh({ error: 'network' }), NOW).stale, false);
  assert.equal(providerState(undefined, NOW).stale, true);
});

test('tile: color follows the lowest remaining amount', () => {
  const t = renderTile('Codex', fresh(), { now: NOW });
  assert.equal(t.color, 'orange');
  assert.equal(t.text, 'Codex  5h 80% 2h  7d 15% 3d');
});

test('tile: gray when offline, with ~, last values, not 100%', () => {
  const t = renderTile('Claude', fresh({ error: 'network', fetchedAt: new Date(NOW - 40 * 60_000).toISOString() }), { now: NOW });
  assert.equal(t.color, 'grey');
  assert.match(t.text, /5h ~80%/);
  assert.doesNotMatch(t.text, /100%/);
});

test('tile: no data at all → N/A', () => {
  const t = renderTile('Claude', { windows: [], error: 'no_oauth_token' }, { now: NOW });
  assert.equal(t.text, 'Claude N/A');
});

test('past resetsAt: window is marked ~ and does not affect the color', () => {
  const p = fresh();
  p.windows[1].resetsAt = new Date(NOW - 1000).toISOString();
  assert.equal(windowExpired(p.windows[1], NOW), true);
  const t = renderTile('Codex', p, { now: NOW });
  assert.match(t.text, /7d ~15% —/);
  assert.equal(t.color, 'green');
});

test('pause after 429: starts at 5 minutes, doubles, caps at an hour, Retry-After', () => {
  assert.equal(nextBackoff(undefined), MIN_INTERVAL_MS);
  assert.equal(nextBackoff(MIN_INTERVAL_MS), 2 * MIN_INTERVAL_MS);
  assert.equal(nextBackoff(MAX_BACKOFF_MS), MAX_BACKOFF_MS);
  assert.equal(nextBackoff(undefined, 1200), 1200_000);
});

test('rate limiting of requests to Claude', () => {
  assert.equal(mayRequest(null, NOW), true);
  assert.equal(mayRequest({ lastAttemptAt: new Date(NOW - 60_000).toISOString() }, NOW), false);
  assert.equal(mayRequest({ lastAttemptAt: new Date(NOW - 295_000).toISOString() }, NOW), true);
  assert.equal(mayRequest({ backoffUntil: new Date(NOW + 1000).toISOString() }, NOW), false);
});

import { claudeStatuslineToUsage } from '../lib/quota-core.mjs';
test('statusline rate_limits → Claude windows with remaining amount', () => {
  const u = claudeStatuslineToUsage({ five_hour: { used_percentage: 23.5, resets_at: 1738425600 }, seven_day: { used_percentage: 41.2, resets_at: 1738857600 } });
  assert.equal(u.five_hour.utilization, 23.5);
  assert.equal(u.five_hour.resets_at, '2025-02-01T16:00:00.000Z');
  const { windows } = normalizeClaude(u);
  assert.equal(windows.length, 2);
  assert.deepEqual(claudeStatuslineToUsage({}), {});
});

test('Antigravity: real sample (Gemini Models only, sorted 5h then 7d)', () => {
  const sample = JSON.parse(readFileSync(new URL('../docs/samples/antigravity-usage.sanitized.json', import.meta.url)));
  const { windows } = normalizeAntigravity(sample);
  assert.deepEqual(windows.map((w) => w.label), ['5h', '7d']);
  assert.equal(windows[0].remainingPercent, 99);
  assert.equal(windows[0].resetsAt, '2026-12-11T00:11:24.000Z');
  assert.equal(windows[1].remainingPercent, 68.4);
  assert.equal(windows[1].resetsAt, '2026-12-12T21:52:13.000Z');
});

test('Antigravity: untouched, depleted, null, and error responses', () => {
  const full = normalizeAntigravity({
    status: 'SUCCESS',
    command: {
      data: {
        groups: [
          {
            name: 'Gemini Models',
            buckets: [
              { id: 'gemini-5h', window: '5h', remaining_fraction: 1 },
              { id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0, reset_time: '2026-12-12T00:00:00Z' },
              { id: 'gemini-null', window: 'daily', remaining_fraction: null },
            ],
          },
          {
            name: 'Claude and GPT models',
            buckets: [{ id: '3p-5h', window: '5h', remaining_fraction: 0.2 }],
          },
        ],
      },
    },
  });
  assert.deepEqual(full.windows.map((w) => [w.label, w.remainingPercent, w.resetsAt]), [
    ['5h', 100, null],
    ['7d', 0, '2026-12-12T00:00:00.000Z'],
  ]);
  assert.deepEqual(normalizeAntigravity(null).windows, []);
  assert.deepEqual(normalizeAntigravity({ status: 'ERROR', command: { data: { groups: [] } } }).windows, []);
  assert.deepEqual(normalizeAntigravity({ groups: [{ name: 'Claude and GPT models', buckets: [{ id: '3p-5h', window: '5h', remaining_fraction: 1 }] }] }).windows, []);
});
