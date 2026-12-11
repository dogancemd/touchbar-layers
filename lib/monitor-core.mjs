// Data for the Status layer: rates and weather. Pure parsing functions, for node --test.
// Free sources, no API keys and no personal data in requests:
//   Crypto: https://api.coinbase.com/v2/prices/<SYM>-USD/spot
//   Currencies: https://open.er-api.com/v6/latest/<BASE>
//   Stocks: https://query1.finance.yahoo.com/v8/finance/chart/<SYMBOL> (unofficial, may change without notice)
//   Weather: https://api.open-meteo.com/v1/forecast (coordinates from settings.json)
//
// What to collect comes from the layout tiles: "source": "crypto:ETH", "fx:EUR/USD" or "stock:NVDA".
// The old names btcUsd, usdRub, usdThb still work.

export const LEGACY = { btcUsd: 'crypto:BTC', usdRub: 'fx:USD/RUB', usdThb: 'fx:USD/THB' };

export const SOURCES = {
  crypto: (sym) => `https://api.coinbase.com/v2/prices/${encodeURIComponent(sym)}-USD/spot`,
  stock: (sym) => `https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(sym)}?range=1d&interval=1d`,
  fxBase: (base) => `https://open.er-api.com/v6/latest/${encodeURIComponent(base)}`,
  weather: (lat, lon) => `https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lon}&current=temperature_2m,weather_code,is_day`,
};

const num = (x) => (x == null || x === '' || !Number.isFinite(Number(x)) ? null : Number(x));

// Parses a source string: { kind: 'crypto', sym } | { kind: 'stock', sym } | { kind: 'fx', base, quote } | null.
export function parseSource(src) {
  const s = LEGACY[src] ?? src ?? '';
  let m = /^crypto:([A-Za-z0-9]{2,10})$/.exec(s);
  if (m) return { kind: 'crypto', sym: m[1].toUpperCase() };
  m = /^stock:([A-Za-z0-9.\-]{1,10})$/.exec(s);
  if (m) return { kind: 'stock', sym: m[1].toUpperCase() };
  m = /^fx:([A-Za-z]{3})\/([A-Za-z]{3})$/.exec(s);
  if (m) return { kind: 'fx', base: m[1].toUpperCase(), quote: m[2].toUpperCase() };
  return null;
}

// Which requests the tiles of all layers need.
export function marketNeeds(profiles) {
  const sources = new Set();
  const walk = (items) => {
    for (const it of items ?? []) {
      if (it?.type === 'value' && parseSource(it.source)) sources.add(it.source);
      if (it?.type === 'scroll' || it?.type === 'group') walk(it.items);
    }
  };
  for (const p of profiles ?? []) walk(p.items);
  const crypto = new Set();
  const stocks = new Set();
  const fxBases = new Set();
  for (const s of sources) {
    const q = parseSource(s);
    if (q.kind === 'crypto') crypto.add(q.sym);
    else if (q.kind === 'stock') stocks.add(q.sym);
    else fxBases.add(q.base);
  }
  return { sources: [...sources], crypto: [...crypto], stocks: [...stocks], fxBases: [...fxBases] };
}

export function parseSpot(j, sym) {
  const v = num(j?.data?.amount);
  if (v == null || j?.data?.currency !== 'USD') return null;
  return !sym || !j?.data?.base || j.data.base === sym ? v : null;
}

// Latest US-dollar price from a Yahoo chart response, only for the symbol that was asked for.
export function parseStock(j, sym) {
  const m = j?.chart?.result?.[0]?.meta;
  if (!m || m.currency !== 'USD' || (sym && m.symbol?.toUpperCase() !== sym)) return null;
  return num(m.regularMarketPrice);
}

export function parseFxRate(j, base, quote) {
  if (j?.result !== 'success' || j?.base_code !== base) return null;
  return num(j.rates?.[quote]);
}

export function parseWeather(j) {
  const t = num(j?.current?.temperature_2m);
  if (t == null) return null;
  return { tempC: t, code: num(j?.current?.weather_code), isDay: num(j?.current?.is_day) };
}

// Formatting for the Touch Bar.
export function formatUsd(v) {
  if (v == null) return 'N/A';
  if (v >= 1000) return `$${(v / 1000).toFixed(1)}K`;
  if (v >= 100) return `$${v.toFixed(0)}`;
  return v >= 1 ? `$${v.toFixed(2)}` : `$${v.toFixed(4)}`;
}
export function formatRate(v) {
  if (v == null) return 'N/A';
  return v >= 100 ? v.toFixed(1) : v.toFixed(2);
}
export function formatTemp(t) {
  if (t == null) return 'N/A';
  const r = Math.round(t);
  return `${r === 0 ? 0 : r}°`;
}

// Poll result: success replaces the value; an error keeps the previous one and sets error.
export function mergeField(prev, value, now) {
  if (value != null) return { value, fetchedAt: new Date(now).toISOString(), error: null };
  return { ...(prev ?? { value: null, fetchedAt: null }), error: 'fetch_failed', errorAt: new Date(now).toISOString() };
}
