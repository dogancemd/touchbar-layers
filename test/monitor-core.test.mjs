import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseSpot, parseStock, parseFxRate, parseSource, marketNeeds, parseWeather, formatUsd, formatRate, formatTemp, mergeField } from '../lib/monitor-core.mjs';

test('crypto: parsing and formatting', () => {
  assert.equal(parseSpot({ data: { amount: '47352.8', currency: 'USD', base: 'BTC' } }, 'BTC'), 47352.8);
  assert.equal(parseSpot({ data: { amount: '1', currency: 'USD', base: 'ETH' } }, 'BTC'), null);
  assert.equal(parseSpot({ data: { amount: 'x', currency: 'USD' } }), null);
  assert.equal(parseSpot(null), null);
  assert.equal(formatUsd(47352.8), '$47.4K');
  assert.equal(formatUsd(0.1234), '$0.1234');
  assert.equal(formatUsd(null), 'N/A');
});

test('currencies: any pair, only a successful response with the right base', () => {
  const j = { result: 'success', base_code: 'USD', rates: { RUB: 83.5, THB: 33.85 } };
  assert.equal(parseFxRate(j, 'USD', 'THB'), 33.85);
  assert.equal(parseFxRate(j, 'EUR', 'THB'), null);
  assert.equal(parseFxRate({ result: 'error' }, 'USD', 'RUB'), null);
  assert.equal(formatRate(83.544), '83.54');
  assert.equal(formatRate(133.5), '133.5');
});

test('tile sources: new and old names', () => {
  assert.deepEqual(parseSource('fx:eur/usd'), { kind: 'fx', base: 'EUR', quote: 'USD' });
  assert.deepEqual(parseSource('usdRub'), { kind: 'fx', base: 'USD', quote: 'RUB' });
  assert.deepEqual(parseSource('btcUsd'), { kind: 'crypto', sym: 'BTC' });
  assert.equal(parseSource('tempC'), null);
  const n = marketNeeds([{ items: [
    { type: 'value', source: 'crypto:ETH' }, { type: 'value', source: 'fx:EUR/USD' },
    { type: 'value', source: 'usdThb' }, { type: 'value', source: 'tempC' },
  ] }]);
  assert.deepEqual(n.crypto, ['ETH']);
  assert.deepEqual(n.fxBases.sort(), ['EUR', 'USD']);
});

test('tile sources inside scroll and group tiles are collected too', () => {
  const n = marketNeeds([{ items: [
    { type: 'scroll', width: 330, items: [{ type: 'value', source: 'crypto:BTC' }, { type: 'value', source: 'fx:CHF/TRY' }] },
    { type: 'group', items: [{ type: 'value', source: 'fx:CHF/USD' }] },
  ] }]);
  assert.deepEqual(n.sources, ['crypto:BTC', 'fx:CHF/TRY', 'fx:CHF/USD']);
  assert.deepEqual(n.fxBases, ['CHF']);
});

test('weather: parsing and formatting', () => {
  assert.deepEqual(parseWeather({ current: { temperature_2m: 33.1, weather_code: 51, is_day: 1 } }), { tempC: 33.1, code: 51, isDay: 1 });
  assert.equal(parseWeather({ current: {} }), null);
  assert.equal(formatTemp(-0.4), '0°');
  assert.equal(formatTemp(29.6), '30°');
});

test('a polling error keeps the previous value instead of clearing it', () => {
  const ok = mergeField(null, 5, 0);
  const bad = mergeField(ok, null, 1000);
  assert.equal(bad.value, 5);
  assert.equal(bad.error, 'fetch_failed');
  assert.equal(mergeField(null, null, 0).value, null);
});

test('stocks: parsing only the symbol that was asked for, in dollars', () => {
  const j = (symbol, currency, price) => ({ chart: { result: [{ meta: { symbol, currency, regularMarketPrice: price } }] } });
  assert.deepEqual(parseSource('stock:nvda'), { kind: 'stock', sym: 'NVDA' });
  assert.equal(parseStock(j('NVDA', 'USD', 126.35), 'NVDA'), 126.35);
  assert.equal(parseStock(j('ANT', 'USD', 116.36), 'NVDA'), null);
  assert.equal(parseStock(j('NESN.SW', 'CHF', 90), 'NESN.SW'), null);
  assert.equal(parseStock({ chart: { result: null, error: { code: 'Not Found' } } }, 'XXXX'), null);
  assert.equal(parseStock(null, 'NVDA'), null);
  const n = marketNeeds([{ items: [{ type: 'value', source: 'stock:NVDA' }, { type: 'value', source: 'stock:ANT' }] }]);
  assert.deepEqual(n.stocks, ['NVDA', 'ANT']);
  assert.deepEqual(n.fxBases, []);
});
