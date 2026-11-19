const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

const watchDirs = [
  path.resolve(__dirname, '../coroute_app/_incoming'),
  path.resolve('C:/Users/santhosh/Downloads'),
  path.resolve(__dirname, '..')
];

const knownZips = new Set([
  'pull_r34.zip',
  'r30_sync.zip',
  'r31_sync.zip',
  'r7b.zip',
  'busy-pascal.zip'
]);

function findNewReleaseZip() {
  for (const dir of watchDirs) {
    if (!fs.existsSync(dir)) continue;
    try {
      const files = fs.readdirSync(dir);
      for (const file of files) {
        if (!file.endsWith('.zip')) continue;
        if (knownZips.has(file)) continue;
        const fullPath = path.join(dir, file);
        try {
          const stat = fs.statSync(fullPath);
          // Check if file was modified recently (e.g. within last 24h)
          if (Date.now() - stat.mtimeMs < 24 * 3600 * 1000 && stat.size > 1000) {
            return { path: fullPath, file, stat };
          }
        } catch (e) {}
      }
    } catch (e) {}
  }
  return null;
}

const found = findNewReleaseZip();
if (found) {
  console.log(`[+] New release zip found: ${found.path} (${(found.stat.size / 1024).toFixed(1)} KB)`);
  process.exit(0);
} else {
  console.log('[-] No new release zip file detected yet.');
  process.exit(1);
}
