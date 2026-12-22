#!/usr/bin/env node
// Runs in-keyboard dictation's capture page (KeyboardWebCapture.page) against a fake
// microphone: the microphone kept open after a dictation, its reuse with the lead-in, the
// known input, and every way it closes. Usage: node scripts/test-capture-page.js
const fs = require('fs');
const path = require('path');
const swift = fs.readFileSync(path.join(__dirname, '..', 'HEXKeyboard', 'KeyboardWebCapture.swift'), 'utf8');
const start = swift.indexOf('private static let page = """') + 'private static let page = """'.length;
const page = swift.slice(start, swift.indexOf('"""', start));
if (page.includes('\\')) { console.log('FAIL the page holds a backslash, which Swift would read as an escape'); process.exit(1); }
const script = page.split('<script>')[1].split('</script>')[0];
const posts = []; let gumCalls = []; let tracks = [];
let devices = [{kind:'audioinput', label:'iPhone Microphone', deviceId:'dev-iphone'}];
class Track { constructor(id){ this.readyState='live'; this.muted=false; const d=devices.find(x=>x.deviceId===id)||devices[0]; this.label=d.label; this.id=d.deviceId; } stop(){ this.readyState='ended'; } getSettings(){ return {deviceId:this.id}; } }
class Stream { constructor(id){ this.t=new Track(id); tracks.push(this.t);} getTracks(){return [this.t];} getAudioTracks(){return [this.t];} }
let nodes = []; let failProcessor = false; let hang = '';
class Ctx { constructor(){ this.sampleRate=16000; this.state='suspended'; } async resume(){ if (hang==='resume-running') { this.state='running'; return new Promise(()=>{}); } if (hang==='resume') return new Promise(()=>{}); this.state='running'; } async close(){ if (hang==='close') return new Promise(()=>{}); this.state='closed'; }
  createMediaStreamSource(){ return {connect(){}, disconnect(){}}; }
  createScriptProcessor(n){ if (failProcessor) throw new Error('no processor'); const node={n, connect(){}, disconnect(){}, onaudioprocess:null}; nodes.push(node); return node; }
  get destination(){ return {}; } }
global.AudioContext = Ctx;
global.webkit = { messageHandlers: { hex: { postMessage: (m) => { if (m.type !== 'trace') posts.push(m); } } } };
Object.defineProperty(globalThis, 'navigator', { configurable: true, writable: true, value: { mediaDevices: {
  getUserMedia: async (c) => { gumCalls.push(JSON.stringify(c)); const ex = c.audio.deviceId && c.audio.deviceId.exact;
    if (ex && !devices.find(d=>d.deviceId===ex)) { const e = new Error('gone'); e.name='OverconstrainedError'; throw e; }
    return new Stream(ex || devices[0].deviceId); },
  enumerateDevices: async () => devices.slice() } } });
global.btoa = (b) => Buffer.from(b, 'binary').toString('base64');
eval(script + '\n;global.api={hexStart,hexStop,hexStandby,state:()=>({running,lingering:!!lingering,held:held.length,heldSamples}),ctx:()=>ctx,known:()=>({...knownInputs})};');
const live = () => tracks.filter(t => t.readyState === 'live').length;
const node = () => nodes[nodes.length-1];
const feed = (v, frames=1024) => node().onaudioprocess({ inputBuffer: { getChannelData: () => new Float32Array(frames).fill(v) } });
const types = () => posts.map(p=>p.type + (p.message ? ":"+p.message : ""));
const assert = (c, m) => { if (!c) { console.log('FAIL', m, JSON.stringify(types())); process.exit(1);} else console.log('ok  ', m); };
const samplesIn = (p) => Buffer.from(p.data,'base64').length/2;
(async () => {
  const {hexStart, hexStop, hexStandby, state} = global.api; const api = global.api;
  await hexStart(null, true, false, 350);
  assert(types().includes('started') && gumCalls.length===1, 'cold start opens the microphone once');
  feed(0.5);
  assert(types().filter(t=>t==='pcm').length===1, 'running audio is posted');
  // stop with linger: flush buffer arrives during wait
  const p = hexStop(false, 45000); feed(0.5); await p;
  assert(types().slice(-1)[0]==='stopped' && state().lingering && tracks[0].readyState==='live', 'stop with linger keeps the track live and reports stopped');
  const pcmBefore = posts.filter(p=>p.type==='pcm').length;
  for (let i=0;i<30;i++) feed(0.25);  // 30*1024 = 1.92 s
  assert(posts.filter(p=>p.type==='pcm').length===pcmBefore, 'nothing is posted while lingering');
  assert(state().heldSamples <= 16000 + 1024 && state().heldSamples >= 16000, 'held keeps about the newest second');
  posts.length = 0;
  await hexStart(null, true, false, 350);
  assert(gumCalls.length===1, 'a matching start reuses the open microphone');
  assert(posts[0].type==='started' && posts[1] && posts[1].type==='pcm', 'reuse posts started then the lead-in');
  assert(samplesIn(posts[1])===5600, 'lead-in is 350 ms at 16 kHz (got '+samplesIn(posts[1])+')');
  feed(0.5); assert(posts.filter(p=>p.type==='pcm').length===2, 'audio flows after reuse');
  // discard stop: full release
  await hexStop(true);
  assert(!state().lingering && tracks[0].readyState==='ended', 'a discarding stop closes the microphone');
  // next cold start asks for the cached input directly, no enumerate
  let enumerated = 0; const en = navigator.mediaDevices.enumerateDevices; navigator.mediaDevices.enumerateDevices = async () => { enumerated++; return en(); };
  await hexStart(null, true, false, 350);
  assert(gumCalls.length===2 && gumCalls[1].includes('"exact":"dev-iphone"') && enumerated===0, 'cold start asks for the known input without listing devices');
  // linger then a hide (stop discard) while lingering
  let q = hexStop(false, 45000); feed(0.1); await q;
  assert(state().lingering, 'lingering again');
  posts.length = 0; await hexStop(true);
  assert(!state().lingering && tracks[1].readyState==='ended' && types().includes('lingerEnded') && types().includes('stopped'), 'stop while lingering closes it (keyboard hide)');
  // linger then start with different options => cold
  await hexStart(null, true, false, 350); q = hexStop(false, 45000); feed(0.1); await q;
  await hexStart(null, true, true, 350);
  assert(gumCalls.length===4 && tracks[2].readyState==='ended', 'different options close the lingering microphone and open a new one');
  // muted track while lingering => closes
  q = hexStop(false, 45000); feed(0.1); await q;
  tracks[3].onmute && tracks[3].onmute();
  assert(!state().lingering, 'a muted track (interruption) closes a lingering microphone');
  // linger timeout
  await hexStart(null, true, false, 350); q = hexStop(false, 50); feed(0.1); await q;
  await new Promise(r=>setTimeout(r,120));
  assert(!state().lingering && tracks[tracks.length-1].readyState==='ended', 'linger times out and closes');
  // stop without linger behaves as before
  await hexStart(null, true, false, 350); q = hexStop(false, 0); feed(0.1); await q;
  assert(!state().lingering && tracks[tracks.length-1].readyState==='ended', 'plain stop closes as before');
  // Mic on with keyboard: standby opens without recording, the first start reuses it.
  await hexStop(true);
  let g = gumCalls.length; posts.length = 0;
  await hexStandby(null, true, false, 300000);
  assert(gumCalls.length === g + 1 && types().includes('standby') && !types().includes('started') && state().lingering && !state().running, 'standby opens the microphone without starting a dictation');
  for (let i = 0; i < 5; i++) feed(0.3);
  assert(!types().includes('pcm'), 'standby posts no audio');
  await hexStandby(null, true, false, 300000);
  assert(gumCalls.length === g + 1, 'standby again only refreshes the open microphone');
  posts.length = 0;
  await hexStart(null, true, false, 350);
  assert(gumCalls.length === g + 1 && posts[0].type === 'started' && posts[1].type === 'pcm' && samplesIn(posts[1]) === 5120, 'the first start after standby reuses it with the lead-in held so far');
  q = hexStop(false, 300000); feed(0.1); await q;
  // A start while the standby open is still in progress waits for it and reuses it.
  await hexStop(true);
  g = gumCalls.length; posts.length = 0;
  const opening = hexStandby(null, true, false, 300000);
  const starting = hexStart(null, true, false, 350);
  await opening; await starting;
  assert(gumCalls.length === g + 1 && types().filter(t => t === 'started').length === 1 && state().running, 'a tap during the standby open reuses it');
  await hexStop(true);
  // A hide during the standby open closes it.
  g = gumCalls.length;
  const open2 = hexStandby(null, true, false, 300000);
  await hexStop(true);
  await open2;
  assert(!state().lingering && tracks[tracks.length - 1].readyState === 'ended', 'a stop during the standby open closes it');
  // Review fixes. Two standby opens, then a hide while the first is still opening: neither
  // opens the microphone behind the hidden keyboard.
  let a = hexStandby(null, true, false, 300000), b = hexStandby(null, true, false, 300000);
  await hexStop(true); await a; await b;
  assert(live() === 0 && !state().lingering, 'a hide cancels a standby waiting behind another');
  // A tap during a standby open, then a slide off: the start doesn't open it afterwards.
  a = hexStandby(null, true, false, 300000); b = hexStart(null, true, false, 350);
  await hexStop(true); await a; await b;
  assert(live() === 0 && !state().running && !state().lingering, 'a stop cancels a start waiting for the standby open');
  // A standby that fails after taking the stream on releases it.
  failProcessor = true; posts.length = 0;
  await hexStandby(null, true, false, 300000);
  failProcessor = false;
  assert(live() === 0 && !state().lingering && types().includes('lingerEnded'), 'a failed standby leaves no microphone open');
  assert(api.ctx() === null && live() === 0, 'a failed standby clears the stream and context');
  // Standby for other options: the old one ends, then the new one is open (Swift marks it
  // lingering again on "standby").
  await hexStandby(null, true, false, 300000); posts.length = 0;
  await hexStandby(null, true, true, 300000);
  const order = types().filter(t => t === 'lingerEnded' || t === 'standby');
  assert(order.join() === 'lingerEnded,standby' && live() === 1, 'standby for other options reports lingerEnded then standby');
  // A context suspended while lingering closes the microphone.
  const c0 = api.ctx(); c0.state = 'suspended'; c0.onstatechange();
  assert(!state().lingering && live() === 0, 'a suspended context closes a lingering microphone');
  // A USB label that isn't plugged in falls back to the iPhone: that isn't kept for the label.
  await hexStart('USB Mic', true, false, 350); await hexStop(true);
  assert(!('["USB Mic",true]' in api.known()), 'the iPhone fallback is not cached for a missing USB label');
  devices.push({kind:'audioinput', label:'USB Mic', deviceId:'dev-usb'});
  await hexStart('USB Mic', true, false, 350);
  assert(tracks[tracks.length - 1].label === 'USB Mic' && api.known()['["USB Mic",true]'] === 'dev-usb', 'once plugged in, the USB microphone is used and cached');
  await hexStop(true);
  navigator.mediaDevices.ondevicechange();
  assert(Object.keys(api.known()).length === 0, 'a device change clears the known inputs');
  // Stalls: WebKit leaves a promise unanswered, or an open microphone sends nothing.
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  await hexStop(true); posts.length = 0; hang = 'resume';
  await hexStart(null, true, false, 350, 0, undefined, 100);
  hang = '';
  assert(types().includes('error:Stalled: audio context suspended') && live() === 0 && !state().running, 'an audio context that never runs reports a stall and closes the microphone');
  posts.length = 0; hang = 'resume-running';
  await hexStart(null, true, false, 350, 0, undefined, 100);
  assert(types().includes('started') && !types().some(t => t.startsWith('error')), 'a running context whose resume never answers goes on');
  await hexStop(true); hang = '';
  posts.length = 0; await hexStart(null, true, false, 350, 0, undefined, 100);
  assert(types().includes('started'), 'the start after a stalled one works');
  await wait(150);
  assert(types().includes('error:Stalled: no audio from an open microphone'), 'an open microphone that sends nothing reports a stall');
  await hexStop(true); posts.length = 0; await hexStart(null, true, false, 350, 0, undefined, 100); feed(0.5); await wait(150);
  assert(!types().some(t => t.startsWith('error')), 'a capture that sends audio reports no stall');
  hang = 'close'; q = hexStop(false, 0); feed(0.1); await q; hang = ''; posts.length = 0;
  await hexStart(null, true, false, 350, 0, undefined, 100);
  assert(types().includes('started'), 'a close that never returns does not hold up the next start');
  feed(0.5); q = hexStop(false, 45000); feed(0.1); await q; feed(0.2);
  g = gumCalls.length; await wait(600); posts.length = 0;
  await hexStart(null, true, false, 350, 0, undefined, 100);
  assert(gumCalls.length === g + 1 && live() === 1 && types().includes('started'), 'a lingering microphone gone silent is opened again, not reused');
  await hexStop(true); posts.length = 0;
  hang = 'resume'; await hexStart(null, true, false, 350, 0, undefined, 100); hang = '';
  await hexStop(true); await wait(150);
  assert(live() === 0 && !types().includes('started'), 'a stop after a stall leaves nothing open');
  console.log('ALL PASSED'); process.exit(0);
})();
