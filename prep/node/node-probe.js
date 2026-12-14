// What Heroic's backend needs from Node in MacShack, in one line: files in HOME, HTTPS (Node's own OpenSSL and CA
// list), and V8 without JIT. Exits 3 either way: MacShack checks that process.exit ends only Node and reports 3.
// expects: "node probe ok v22.x fs=1 https=200 jitless=1" then exit code 3
const fs = require('fs');
const https = require('https');
const path = require('path');

function fileCheck() {
  try {
    const file = path.join(process.env.HOME, 'node-probe.tmp');
    const text = `node probe ${process.pid} ${Date.now()}`;
    fs.writeFileSync(file, text);
    const back = fs.readFileSync(file, 'utf8');
    fs.unlinkSync(file);
    return back === text ? 1 : 0;
  } catch (e) {
    console.error(`node probe: files: ${e.message}`);
    return 0;
  }
}

function httpsStatus() {
  return new Promise((resolve) => {
    const req = https.get('https://nodejs.org/dist/index.json', (res) => {
      res.resume();   // only the status matters
      resolve(res.statusCode);
    });
    req.setTimeout(20000, () => req.destroy(new Error('timed out')));
    req.on('error', (e) => {
      console.error(`node probe: https: ${e.message}`);
      resolve(0);
    });
  });
}

(async () => {
  const fsOk = fileCheck();
  const status = await httpsStatus();
  const jitless = process.execArgv.includes('--jitless') ? 1 : 0;
  const ok = fsOk === 1 && status === 200 && jitless === 1;
  console.log(`node probe ${ok ? 'ok' : 'failed'} ${process.version} fs=${fsOk} https=${status} jitless=${jitless}`);
  process.exit(3);
})();
