// What a page needs from the shell, checked on the phone itself. The second time it opens, it
// also finds what the first one kept.
const shell = (method, ...args) =>
  window.webkit.messageHandlers.shell.postMessage({ method, args });
const results = [];
const check = async (name, run) => {
  let ok = false;
  let detail = '';
  try {
    const got = await Promise.race([
      run(),
      new Promise((_, no) => setTimeout(() => no(new Error('timeout')), 20000)),
    ]);
    ok = got === true || (Array.isArray(got) && got[0] === true);
    detail = Array.isArray(got) ? String(got[1]) : got === true ? '' : JSON.stringify(got);
  } catch (e) {
    detail = `${e?.name}: ${e?.message ?? e}`;
  }
  results.push({ name, ok, detail });
  const li = document.createElement('li');
  li.textContent = `${ok ? 'ok' : 'FAIL'} ${name} ${detail}`;
  if (!ok) li.className = 'bad';
  document.getElementById('list').append(li);
  await shell('report', JSON.stringify({ done: false, results }));
};
const idb = () =>
  new Promise((yes, no) => {
    const r = indexedDB.open('shell', 1);
    r.onupgradeneeded = () => r.result.createObjectStore('files');
    r.onsuccess = () => yes(r.result);
    r.onerror = () => no(r.error);
  });
const ask = (r) =>
  new Promise((yes, no) => ((r.onsuccess = () => yes(r.result)), (r.onerror = () => no(r.error))));

const again = localStorage.getItem('opened') !== null;
await check('secure page', () => [
  isSecureContext && !!crypto.subtle,
  `${location.origin} ${navigator.userAgent}`,
]);
await check('own files', async () => {
  const js = await fetch('/twice.js');
  return [
    js.ok && js.headers.get('content-type').startsWith('text/javascript'),
    js.headers.get('content-type'),
  ];
});
await check('missing file', async () => (await fetch('/nothing.js')).status === 404);
await check('nothing outside www', async () => [
  (await fetch('/%2e%2e/shell.json')).status === 404 &&
    (await fetch('/..%2fInfo.plist')).status === 404,
]);
await check('policy: no eval', () => {
  try {
    return (0, eval)('1') === 0;
  } catch (e) {
    return e instanceof EvalError;
  }
});
await check('policy: no other address', async () => {
  const seen = new Promise((yes) =>
    addEventListener('securitypolicyviolation', (e) => yes(e.violatedDirective), { once: true }),
  );
  await fetch('https://example.com/').catch(() => undefined);
  return [(await seen).startsWith('connect-src'), await seen];
});
await check('module worker', async () => {
  const w = new Worker('/worker.js', { type: 'module' });
  const got = await new Promise(
    (yes, no) => (
      (w.onmessage = (e) => yes(e.data)),
      (w.onerror = (e) => no(new Error(e.message))),
      w.postMessage(21)
    ),
  );
  return [got.value === 42 && got.secure && got.video && got.bitmap, JSON.stringify(got)];
});
await check('WebCodecs', async () => {
  const config = { codec: 'avc1.640028', width: 720, height: 1280, bitrate: 4e6, framerate: 30 };
  const enc = await VideoEncoder.isConfigSupported(config);
  const dec = await VideoDecoder.isConfigSupported({ codec: 'avc1.640028' });
  return [
    typeof VideoEncoder === 'function',
    `encode ${enc.supported}, decode ${dec.supported}, audio ${typeof AudioEncoder}`,
  ];
});
await check('WebGL 2', () => !!document.createElement('canvas').getContext('webgl2'));
await check('storage keeps a file', async () => {
  const db = await idb();
  if (again) {
    const blob = await ask(db.transaction('files').objectStore('files').get('a'));
    return [blob instanceof Blob && blob.size === 3000000, `again, ${blob?.size}`];
  }
  await ask(
    db
      .transaction('files', 'readwrite')
      .objectStore('files')
      .put(new Blob([new Uint8Array(3000000)]), 'a'),
  );
  return [true, 'first time'];
});
// Before the microphone: a page that records may play as it likes.
await check('a video shows its picture without a tap', async () => {
  const video = document.createElement('video');
  video.muted = true;
  video.playsInline = true;
  video.preload = 'auto';
  const states = [];
  for (const type of ['loadedmetadata', 'loadeddata', 'canplay', 'seeked', 'error', 'suspend']) {
    video.addEventListener(type, () => states.push(`${type} ${video.readyState}`));
  }
  video.src = URL.createObjectURL(await (await fetch('/clip.mp4')).blob());
  const until = async (ready) => {
    for (let i = 0; i < 80 && !ready(); i++) await new Promise((r) => setTimeout(r, 100));
    return ready();
  };
  const loaded = await until(() => video.readyState >= 2);
  video.currentTime = 2;
  const sought = await until(() => !video.seeking && video.readyState >= 2);
  const c = document.createElement('canvas');
  c.width = c.height = 8;
  const g = c.getContext('2d');
  g.drawImage(video, 0, 0, 8, 8);
  const light = g.getImageData(0, 0, 8, 8).data.reduce((n, v, i) => (i % 4 === 3 ? n : n + v), 0);
  return [loaded && sought && light > 0, `${states.join(', ')}; light ${light}`];
});
await check('microphone', async () => {
  const s = await navigator.mediaDevices.getUserMedia({ audio: true });
  const n = s.getAudioTracks().length;
  s.getTracks().forEach((t) => t.stop());
  return n === 1;
});
const png = async () => {
  const c = document.createElement('canvas');
  c.width = c.height = 64;
  const g = c.getContext('2d');
  g.fillStyle = '#ff5a3c';
  g.fillRect(0, 0, 64, 64);
  return c.toDataURL('image/png').split(',')[1];
};
await check('saves in Photos', async () => {
  const data = await png();
  const id = await shell('begin', 'teste/ação.png', 'image/png', 1000);
  const cut = Math.floor(data.length / 8) * 4;
  const wrote =
    (await shell('write', id, data.slice(0, cut))) && (await shell('write', id, data.slice(cut)));
  const outcome = await shell('finish', id, false);
  return [id !== '' && wrote && outcome === 'saved', outcome];
});
await check(
  'a file that does not fit',
  async () => (await shell('begin', 'a.mp4', 'video/mp4', 9e15)) === '',
);
await check(
  'a file nobody opened',
  async () =>
    (await shell('write', 'x', 'AAAA')) === false &&
    (await shell('finish', 'x', false)) === 'failed',
);
await check('unknown method', () =>
  shell('format').then(
    () => false,
    (e) => String(e).includes('unknown method'),
  ),
);
await check('theme, screen on and tap', async () => {
  await shell('awake', true, 'test');
  await shell('awake', false, '');
  await shell('haptic', true);
  await shell('theme', false);
  await shell('theme', true);
  return true;
});
localStorage.setItem('opened', '1');
await shell('report', JSON.stringify({ done: true, again, results }));
