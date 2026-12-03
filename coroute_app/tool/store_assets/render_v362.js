#!/usr/bin/env node
'use strict';
/**
 * v3.62: renders the approved redesign boards (docs/design/v3.62_redesign/*.dc.html) into the website phone screens
 *   gateway/public/assets/screens/<name>-{320,480,636}.{avif,webp} + <name>-480.png   (636 x 1386, the size the pages declare)
 *
 *   node tool/store_assets/render_v362.js            # every screen in JOBS
 *   node tool/store_assets/render_v362.js sheet [names] # contact sheets of the full boards only (to pick crops)
 *   node tool/store_assets/render_v362.js home club  # only these names
 *
 * Each board is copied to a temp folder with the canvas support.js line removed and the Google Fonts link replaced by
 * the site's own Manrope (offline), rendered in headless Edge (puppeteer-core from gateway/node_modules) at a device
 * scale of 636 / 390, and cut to one phone: x offset, 390 x 850 (an 844-tall phone gets 6 px of its own background
 * at the bottom; taller boards keep their top). Encoding matches tool/store_assets/render.js (Pillow).
 * The boards use made-up names and town-level places only (DESIGN_BRIEF.md); safety texts are the app's own words.
 */
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');

const ROOT = path.join(__dirname, '..', '..');
const BOARDS = path.join(ROOT, 'docs', 'design', 'v3.62_redesign');
const OUT = path.join(ROOT, 'gateway', 'public', 'assets', 'screens');
const FONTS = path.join(ROOT, 'gateway', 'public', 'fonts');
const EDGE = process.env.EDGE_PATH || 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
const W = 390;
const H = 850; // 636 x 1386 / (636 / 390)

/** name -> [board, x offset of the phone on the board, y offset, optional phone height]. Names are what the pages reference. */
const JOBS = {
  // Same names as the v3.58 screens (the pages and tests use them): the new design replaces the old picture.
  home: ['Home_Default', 0, 0],
  ride: ['Ride_Cockpit', 0, 0],
  explore: ['Exp_Main', 0, 0],
  community: ['Com_Hub', 0, 0],
  welcome: ['Start_Welcome', 35, 33, 794], // slide 1 of 3, below its board label
  crash: ['Safe_Crash', 0, 0],
  sos: ['Safe_SOSSent', 0, 0],
  offline: ['Ride_Offline', 0, 0],
  trip: ['After_Journey', 0, 0],
  profile: ['Profile_Main', 0, 0],
  // New v3.62 screens (letters only: the screens folder name rule in test/website_story_r12.test.js).
  club: ['Club_Page', 0, 0],
  cred: ['Rew_Hub', 0, 0],
  reveal: ['Rew_Reveal', 0, 0],
  levels: ['Rew_Levels', 20, 0], // the rider ladder (left phone)
  ranks: ['Rew_Leaderboard', 0, 0],
  plan: ['Trip_OnePage', 0, 0],
  place: ['Rev_PlaceCard', 21, 80, 754], // the place sheet (left column)
  nudge: ['Rev_StopNudge', 21, 80, 754], // the stop nudge (left column, phone only: the notes beside it are designer text)
  wrapup: ['After_Wrapup', 0, 0],
  points: ['After_Rewards', 0, 0],
  hold: ['Safe_SOSHold', 0, 0],
  // The v3.58 ride screens with a speed dial, replaced by v3.62 screens without one (no speedometers on the site).
  curve: ['Ride_Hazard', 0, 0], // hazard ahead, reported by riders
  intercom: ['Com_Conversation', 20, 0], // trip chat (left phone): ride invite, a fuel stop pin, a voice note, kudos. Ride_Messages showed a speed figure
  finder: ['Safe_Checking', 445, 0, undefined, 'SEES$'], // Calm Alerts "Emergency" (middle phone): the group sees who needs help, the nearest rider is sent to them. Replaces the v3.58 finder picture
  stats: ['After_Report', 0, 0], // ride report: everyone arrived safely
  group: ['Ride_Stops', 0, 0], // pit stop: the pack sees why we stop
  noroute: ['Trip_RideAloneNow', 0, 0], // lone wolf: ride now, no route needed
};

const FONT_CSS = `<style>@font-face{font-family:"Manrope";font-weight:200 800;src:url("file:///${FONTS.replace(/\\/g, '/')}/manrope-latin.woff2") format("woff2")}</style>`;

function prepare(board, dir) {
  let html = fs.readFileSync(path.join(BOARDS, `${board}.dc.html`), 'utf8');
  html = html.replace(/<script src="\.\/support\.js"><\/script>/, '')
    .replace(/<link rel="stylesheet" href="https:\/\/fonts\.googleapis\.com[^>]*>/, FONT_CSS);
  const size = (html.match(/"\$preview":\{"width":(\d+),"height":(\d+)/) || []).slice(1).map(Number);
  const file = path.join(dir, `${board}.html`);
  fs.writeFileSync(file, html);
  return { file, w: size[0] || W, h: size[1] || 844 };
}

function bgAt(png, y) {
  // The colour of the board's bottom row, used to pad an 844-tall phone to 850.
  return execFileSync('python', ['-c', `from PIL import Image\nim=Image.open(r'${png}').convert('RGB')\nprint('#%02x%02x%02x' % im.getpixel((10, min(${y}, im.height-1))))`]).toString().trim();
}

async function main() {
  const puppeteer = require(path.join(ROOT, 'gateway', 'node_modules', 'puppeteer-core'));
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'coroute-v362-'));
  const args = process.argv.slice(2);
  const sheet = args[0] === 'sheet';
  const picked = sheet ? args.slice(1) : args;
  const names = picked.length ? picked : Object.keys(JOBS);
  // BROWSER_URL (e.g. http://127.0.0.1:9333) connects to a headless Edge you started yourself, for machines where a
  // child-process launch is blocked: msedge --headless=new --remote-debugging-port=9333 --user-data-dir=<tmp>
  const browser = process.env.BROWSER_URL
    ? await puppeteer.connect({ browserURL: process.env.BROWSER_URL, defaultViewport: null })
    : await puppeteer.launch({ executablePath: EDGE, headless: true, args: ['--hide-scrollbars', '--force-color-profile=srgb'] });
  try {
    for (const name of names) {
      const job = JOBS[name];
      if (!job) throw new Error(`unknown screen ${name}`);
      const [board, x, y, tall, hide] = job;
      const b = prepare(board, tmp);
      const page = await browser.newPage();
      const scale = sheet ? 1 : 636 / W;
      await page.setViewport({ width: b.w, height: Math.max(b.h, H + y), deviceScaleFactor: scale });
      await page.goto('file:///' + b.file.replace(/\\/g, '/'), { waitUntil: 'load' });
      await page.evaluate(() => document.fonts.ready);
      // hide: a pattern for designer labels on the board (not app text) that are removed before the shot.
      if (hide) await page.evaluate((re) => { for (const el of document.querySelectorAll('div,span,p')) if (!el.children.length && new RegExp(re).test(el.textContent.trim())) el.style.visibility = 'hidden'; }, hide);
      if (sheet) {
        await page.screenshot({ path: path.join(tmp, `sheet_${name}.png`), clip: { x: 0, y: 0, width: b.w, height: b.h } });
        console.log(path.join(tmp, `sheet_${name}.png`));
        await page.close();
        continue;
      }
      const raw = path.join(tmp, `${name}.png`);
      const visible = Math.min(H, tall || b.h - y); // tall: the phone's own height when the board has more below it
      await page.screenshot({ path: raw, clip: { x, y, width: W, height: visible } });
      await page.close();
      const pad = visible < H ? bgAt(raw, Math.round(visible * scale) - 2) : '#000000';
      execFileSync('python', ['-c', ENCODE, raw, OUT, name, pad], { stdio: 'inherit' });
      console.log(`${name} <- ${board} (x ${x}, y ${y}${visible < H ? `, padded ${H - visible} px` : ''})`);
    }
  } finally {
    if (process.env.BROWSER_URL) await browser.disconnect(); else await browser.close();
  }
}

const ENCODE = `
import sys
from PIL import Image
src, out, name, pad = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
im = Image.open(src).convert('RGB')
if im.size != (636, 1386):
    canvas = Image.new('RGB', (636, 1386), pad)
    canvas.paste(im.resize((636, round(im.height * 636 / im.width)), Image.LANCZOS) if im.width != 636 else im, (0, 0))
    im = canvas
for w in (636, 480, 320):
    r = im if w == 636 else im.resize((w, round(1386 * w / 636)), Image.LANCZOS)
    r.save(f'{out}/{name}-{w}.webp', quality=80, method=6)
    r.save(f'{out}/{name}-{w}.avif', quality=55)
    if w == 480:
        r.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(f'{out}/{name}-480.png', optimize=True)
`;

main().catch((e) => { console.error(e); process.exit(1); });
