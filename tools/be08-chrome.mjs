import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdir, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

export async function captureBorrowerScreens(origin, token) {
  const output = resolve(origin.endsWith(':7370') ? '.local-dev/handover-services' : '.local-dev/be08');
  await mkdir(output, { recursive: true });
  const profile = await mkdtemp(resolve(output, 'headless-'));
  const chromeExecutable = process.env.CHROME_PATH
    ?? resolve(process.env.ProgramFiles, 'Google/Chrome/Application/chrome.exe');
  const chrome = spawn(chromeExecutable,
    ['--headless=new', '--incognito', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run', 'about:blank'],
    { windowsHide: true, stdio: 'ignore' });
  let socket;
  try {
    let port;
    for (let attempt = 0; !port && attempt < 50 && chrome.exitCode === null; attempt++) {
      port = (await readFile(resolve(profile, 'DevToolsActivePort'), 'utf8').catch(() => '')).split('\n')[0];
      if (!port) await delay(200);
    }
    assert.ok(port, 'Chrome DevTools did not start');
    const pages = await (await fetch(`http://127.0.0.1:${port}/json/list`, { signal: AbortSignal.timeout(5000) })).json();
    socket = new WebSocket(pages.find(page => page.type === 'page').webSocketDebuggerUrl);
    await Promise.race([
      new Promise((accept, reject) => { socket.onopen = accept; socket.onerror = reject; }),
      delay(7000).then(() => { throw Error('Chrome DevTools connection timed out'); }),
    ]);
    let id = 0;
    const callbacks = new Map();
    socket.onmessage = (event) => {
      const message = JSON.parse(event.data);
      callbacks.get(message.id)?.(message);
      callbacks.delete(message.id);
    };
    const cdp = (method, params = {}) => new Promise((accept, reject) => {
      const request = ++id;
      const timer = setTimeout(() => reject(Error(`${method} timed out`)), 7500);
      callbacks.set(request, response => {
        clearTimeout(timer);
        if (response.error) reject(Error(`${method} failed`));
        else accept(response.result);
      });
      socket.send(JSON.stringify({ id: request, method, params }));
    });
    const evaluate = async (expression) => {
      const result = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
      if (result.exceptionDetails) throw Error('Chrome fixture operation failed');
      return result.result.value;
    };
    const viewport = (width, height) => cdp('Emulation.setDeviceMetricsOverride',
      { width, height, deviceScaleFactor: 1, mobile: false });
    const click = async (x, y) => {
      await cdp('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
      await cdp('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
    };
    const find = (label) => evaluate(`(() => {
      function locate(root) {
        for (const node of root.querySelectorAll('*')) {
          const bounds = node.getBoundingClientRect();
          if (bounds.width && bounds.height &&
              (node.getAttribute('aria-label') === ${JSON.stringify(label)} ||
               (node.matches('flt-semantics') &&
                [node.getAttribute('aria-label'), node.textContent.trim()].some(text =>
                  text?.split(String.fromCharCode(10))[0] === ${JSON.stringify(label)})))) {
            return [bounds.x + bounds.width / 2, bounds.y + bounds.height / 2];
          }
          if (node.shadowRoot) {
            const position = locate(node.shadowRoot);
            if (position) return position;
          }
        }
      }
      return locate(document);
    })()`);
    const waitFor = async (label) => {
      for (let attempt = 0; attempt < 25; attempt++) {
        const position = await find(label);
        if (position) return position;
        await delay(200);
      }
      throw Error(`Chrome could not find ${label}`);
    };
    const open = async (label) => click(...await waitFor(label));
    const capture = async (name) => {
      const png = await cdp('Page.captureScreenshot', { format: 'png' });
      await writeFile(resolve(output, `${name}.png`), Buffer.from(png.data, 'base64'));
    };
    await viewport(390, 844);
    await cdp('Page.navigate', { url: origin + '/#/home' });
    for (let attempt = 0; attempt < 25 && await evaluate('location.hash') !== '#/login'; attempt++) {
      await delay(200);
    }
    assert.equal(await evaluate('location.hash'), '#/login');
    await evaluate(`(async () => {
      const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, true, ['encrypt','decrypt']);
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const b64 = data => btoa(String.fromCharCode(...new Uint8Array(data)));
      localStorage.setItem('FlutterSecureStorage', b64(await crypto.subtle.exportKey('raw', key)));
      const payload = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, new TextEncoder().encode(${JSON.stringify(token)}));
      localStorage.setItem('FlutterSecureStorage.accessToken', b64(iv) + '.' + b64(payload));
    })()`);
    await cdp('Page.reload');
    await delay(2000);
    await open('Enable accessibility');
    await waitFor('Notifications');
    await evaluate('history.back()');
    await delay(400);
    const afterBack = await evaluate('location.href');
    assert.notEqual(afterBack, origin + '/#/login');
    if (afterBack === 'about:blank') {
      await cdp('Page.navigate', { url: origin + '/#/home' });
      await open('Enable accessibility');
    }
    await waitFor('Notifications');
    assert.equal(await evaluate('location.hash'), '#/home');
    await open('Notifications');
    await waitFor('Your loan limit is ready');
    await capture('ETF-032-inbox-390');
    await viewport(1440, 900);
    await delay(300);
    await capture('ETF-032-inbox-desktop');
    await open('Back');
    await open('Loans');
    await open('Active synthetic loan');
    await open('View latest payment');
    await waitFor('Payment failed');
    await capture('ETF-035-failed-desktop');
    await open('Back');
    await open('Pay EMI');
    await waitFor('Synthetic outcome');
    await capture('ETF-034-review-desktop');
    await viewport(390, 844);
    await delay(300);
    await capture('ETF-034-review-390');
    await open('Back');
    await open('Back');
    await open('Profile');
    await viewport(390, 1400);
    await open('Delete account');
    await waitFor('Request account deletion');
    await viewport(390, 844);
    await delay(300);
    await capture('ETF-033-deletion-390');
    await evaluate('localStorage.removeItem("FlutterSecureStorage.accessToken")');
    console.log('Chrome captured live ETF-032–035 from the rehearsal app.');
  } finally {
    socket?.close();
    chrome.kill();
  }
}
