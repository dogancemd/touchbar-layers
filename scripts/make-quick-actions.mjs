#!/usr/bin/env node
// Generates Quick Actions (Automator .workflow) for the Fn menu, one per profile.
// Each runs tbl-switch.sh <id>. Takes no input and is available in every app.
//
//   node scripts/make-quick-actions.mjs            create/update
//   node scripts/make-quick-actions.mjs --remove   remove
//   --reset-profiles   replace the user's own layout (profiles.json) with the default one from config/
//
// Writes only to ~/Library/Services and ~/Library/Application Support/touchbar-layers.

import { promises as fs } from 'node:fs';
import { execFileSync } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

// Stable UUIDs: running again produces an identical file for the same action.
const uuid = (seed) => {
  const h = createHash('sha1').update(seed).digest('hex').toUpperCase();
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;
};

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const HOME = os.homedir();
const SERVICES = path.join(HOME, 'Library/Services');
const SUPPORT = path.join(HOME, 'Library/Application Support/touchbar-layers');
const SWITCH = path.join(SUPPORT, 'bin/tbl-switch.sh');
const USER_PROFILES = path.join(SUPPORT, 'profiles.json');
// Every button name we have ever registered: uninstall uses this list to remove only our own entries.
const MANIFEST = path.join(SUPPORT, 'quick-actions.json');
const PREFIX = 'TB ';

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

function plist(v, ind = '') {
  const i2 = ind + '\t';
  if (v === true) return `${ind}<true/>`;
  if (v === false) return `${ind}<false/>`;
  if (typeof v === 'number') return `${ind}<integer>${v}</integer>`;
  if (typeof v === 'string') return `${ind}<string>${esc(v)}</string>`;
  if (Array.isArray(v)) return v.length ? `${ind}<array>\n${v.map((x) => plist(x, i2)).join('\n')}\n${ind}</array>` : `${ind}<array/>`;
  const keys = Object.keys(v);
  if (!keys.length) return `${ind}<dict/>`;
  return `${ind}<dict>\n${keys.map((k) => `${i2}<key>${esc(k)}</key>\n${plist(v[k], i2)}`).join('\n')}\n${ind}</dict>`;
}
const doc = (v) => `<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n${plist(v)}\n</plist>\n`;

function infoPlist(title, color) {
  return {
    NSServices: [{
      NSBackgroundColorName: 'background',
      NSBackgroundSystemColorName: color,
      NSIconName: 'NSActionTemplate', // without an icon, Touch Bar settings don't show the button (verified 2026-12-09)
      NSMenuItem: { default: title },
      NSMessage: 'runWorkflowAsService',
    }],
  };
}

function documentWflow(command, color, seed) {
  const arg = (i, name, def) => ({ 'default value': def, name, required: '0', type: '0', uuid: String(i) });
  return {
    AMApplicationBuild: '528.1',
    AMApplicationVersion: '2.10',
    AMDocumentVersion: '2',
    actions: [{
      action: {
        AMAccepts: { Container: 'List', Optional: true, Types: ['com.apple.cocoa.string'] },
        AMActionVersion: '2.0.3',
        AMApplication: ['Automator'],
        AMParameterProperties: { COMMAND_STRING: {}, CheckedForUserDefaultShell: {}, inputMethod: {}, shell: {}, source: {} },
        AMProvides: { Container: 'List', Types: ['com.apple.cocoa.string'] },
        ActionBundlePath: '/System/Library/Automator/Run Shell Script.action',
        ActionName: 'Run Shell Script',
        ActionParameters: { COMMAND_STRING: command, CheckedForUserDefaultShell: true, inputMethod: 0, shell: '/bin/bash', source: '' },
        BundleIdentifier: 'com.apple.RunShellScript',
        CFBundleVersion: '2.0.3',
        CanShowSelectedItemsWhenRun: false,
        CanShowWhenRun: true,
        Category: ['AMCategoryUtilities'],
        'Class Name': 'RunShellScriptAction',
        InputUUID: uuid(`${seed}:in`),
        Keywords: ['Shell', 'Script', 'Command', 'Run', 'Unix'],
        OutputUUID: uuid(`${seed}:out`),
        UUID: uuid(`${seed}:action`),
        UnlocalizedApplications: ['Automator'],
        arguments: {
          0: arg(0, 'inputMethod', 0),
          1: arg(1, 'CheckedForUserDefaultShell', false),
          2: arg(2, 'source', ''),
          3: arg(3, 'COMMAND_STRING', ''),
          4: arg(4, 'shell', '/bin/sh'),
        },
        conversionLabel: 0,
        isViewVisible: 1,
        location: '309.000000:305.000000',
        nibPath: '/System/Library/Automator/Run Shell Script.action/Contents/Resources/Base.lproj/main.nib',
      },
      isViewVisible: 1,
    }],
    connectors: {},
    workflowMetaData: {
      backgroundColorName: color,
      inputTypeIdentifier: 'com.apple.Automator.nothing',
      outputTypeIdentifier: 'com.apple.Automator.nothing',
      presentationMode: 15,
      processesInput: false,
      serviceInputTypeIdentifier: 'com.apple.Automator.nothing',
      serviceOutputTypeIdentifier: 'com.apple.Automator.nothing',
      serviceProcessesInput: false,
      systemImageName: 'NSActionTemplate',
      useAutomaticInputType: false,
      workflowTypeIdentifier: 'com.apple.Automator.servicesMenu',
    },
  };
}

// Color is tied to the profile: reordering doesn't rewrite files (otherwise checkboxes get lost).
const FIXED_COLORS = { native: 'systemGrayColor', ai: 'systemGreenColor', system: 'systemBlueColor', monitor: 'systemOrangeColor', workspace: 'systemPurpleColor' };
const COLORS = ['systemGrayColor', 'systemGreenColor', 'systemBlueColor', 'systemOrangeColor', 'systemPurpleColor', 'systemTealColor'];

async function main() {
  const remove = process.argv.includes('--remove');
  // Don't overwrite the user's layout: copy the default from config/ only if there isn't one yet (or with --reset-profiles).
  await fs.mkdir(SUPPORT, { recursive: true });
  const haveUser = await fs.access(USER_PROFILES).then(() => true, () => false);
  if (!remove && (!haveUser || process.argv.includes('--reset-profiles'))) {
    await fs.copyFile(path.join(ROOT, 'config/profiles.json'), USER_PROFILES);
  }
  const cfgFile = (await fs.access(USER_PROFILES).then(() => true, () => false)) ? USER_PROFILES : path.join(ROOT, 'config/profiles.json');
  const cfg = JSON.parse(await fs.readFile(cfgFile, 'utf8'));

  // Remove only Quick Actions for profiles that are no longer in the config.
  // Don't re-create existing ones: macOS resets their Touch Bar checkboxes if re-created (verified 2026-12-09).
  // macOS sorts Fn buttons by name (verified 2026-12-09: the order was ⚙️, 📅, 📊, 📱, 🤖).
  // To keep the config order, prefix each name with an invisible character with an increasing code point.
  const ORDER = ['\u200B', '\u200C', '\u2060', '\u2061', '\u2062', '\u2063', '\u2064'];
  const titleOf = (p) => `${ORDER[cfg.profiles.indexOf(p)] ?? ''}${p.fnTitle ?? `${PREFIX}${p.name}`}`;
  const wanted = new Set(remove ? [] : cfg.profiles.map((p) => `${titleOf(p)}.workflow`));
  for (const f of await fs.readdir(SERVICES).catch(() => [])) {
    if (!f.endsWith('.workflow') || wanted.has(f)) continue;
    // We recognize our Quick Actions by their content: they call tbl-switch.sh.
    const wf = await fs.readFile(path.join(SERVICES, f, 'Contents/document.wflow'), 'utf8').catch(() => '');
    if (wf.includes('touchbar-layers/bin/tbl-switch.sh')) await fs.rm(path.join(SERVICES, f), { recursive: true, force: true });
  }
  if (remove) { flush(); console.log('removed'); return; }

  await fs.mkdir(path.dirname(SWITCH), { recursive: true });
  await fs.copyFile(path.join(ROOT, 'scripts/tbl-switch.sh'), SWITCH);
  await fs.chmod(SWITCH, 0o755);

  await fs.mkdir(SERVICES, { recursive: true });
  const made = [];
  for (const [i, p] of cfg.profiles.entries()) {
    const title = titleOf(p);
    const color = FIXED_COLORS[p.id] ?? COLORS[i % COLORS.length];
    const dir = path.join(SERVICES, `${title}.workflow/Contents`);
    await fs.mkdir(dir, { recursive: true });
    const cmd = `"${SWITCH}" ${p.id}`;
    const files = { 'Info.plist': doc(infoPlist(title, color)), 'document.wflow': doc(documentWflow(cmd, color, p.id)) };
    let changed = false;
    for (const [name, body] of Object.entries(files)) {
      const f = path.join(dir, name);
      const old = await fs.readFile(f, 'utf8').catch(() => null);
      if (old !== body) { await fs.writeFile(f, body); changed = true; }
    }
    if (changed) { made.push(title); await new Promise((r) => setTimeout(r, 1100)); } // distinct creation times, in case the menu sorts by them
  }
  // New Quick Actions aren't shown on the Touch Bar by default: enable them explicitly.
  // The entry format is exactly what the Settings pane writes (verified 2026-12-09). With enabled_*=0 keys the Touch Bar didn't show them.
  const known = JSON.parse(await fs.readFile(MANIFEST, 'utf8').catch(() => '{"titles":[]}')).titles ?? [];
  const titles = [...new Set([...known, ...cfg.profiles.map(titleOf)])];
  if (titles.length !== known.length) await fs.writeFile(MANIFEST, JSON.stringify({ titles }, null, 2));
  if (!made.length) { console.log('no changes'); return; }
  for (const title of made) {
    execFileSync('/usr/bin/defaults', ['write', 'pbs', 'NSServicesStatus', '-dict-add', `"(null) - ${title} - runWorkflowAsService"`,
      '{"presentation_modes"={ContextMenu=1;ServicesMenu=1;TouchBar=1;};}']);
  }
  flush();
  try { execFileSync('/usr/bin/killall', ['ControlStrip']); } catch {}
  console.log('created:', made.join(', '));
}

function flush() {
  try { execFileSync('/System/Library/CoreServices/pbs', ['-flush']); } catch {}
}

main().catch((e) => { console.error(e.message); process.exit(1); });
