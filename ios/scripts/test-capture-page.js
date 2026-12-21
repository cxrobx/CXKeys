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
class Track { constructor(id){ this.readyState='live'; this.muted=false; this.label='iPhone Microphone'; this.id=id; } stop(){ this.readyState='ended'; } getSettings(){ return {deviceId:this.id}; } }
class Stream { constructor(id){ this.t=new Track(id); tracks.push(this.t);} getTracks(){return [this.t];} getAudioTracks(){return [this.t];} }
let nodes = [];
class Ctx { constructor(){ this.sampleRate=16000; this.state='suspended'; } async resume(){ this.state='running'; } async close(){ this.state='closed'; }
  createMediaStreamSource(){ return {connect(){}, disconnect(){}}; }
  createScriptProcessor(n){ const node={n, connect(){}, disconnect(){}, onaudioprocess:null}; nodes.push(node); return node; }
  get destination(){ return {}; } }
global.AudioContext = Ctx;
global.webkit = { messageHandlers: { hex: { postMessage: (m) => posts.push(m) } } };
Object.defineProperty(globalThis, 'navigator', { configurable: true, writable: true, value: { mediaDevices: {
  getUserMedia: async (c) => { gumCalls.push(JSON.stringify(c)); return new Stream('dev-iphone'); },
  enumerateDevices: async () => [{kind:'audioinput', label:'iPhone Microphone', deviceId:'dev-iphone'}] } } });
global.btoa = (b) => Buffer.from(b, 'binary').toString('base64');
eval(script + '\n;global.api={hexStart,hexStop,state:()=>({running,lingering:!!lingering,held:held.length,heldSamples})};');
const node = () => nodes[nodes.length-1];
const feed = (v, frames=1024) => node().onaudioprocess({ inputBuffer: { getChannelData: () => new Float32Array(frames).fill(v) } });
const types = () => posts.map(p=>p.type + (p.message ? ":"+p.message : ""));
const assert = (c, m) => { if (!c) { console.log('FAIL', m, JSON.stringify(types())); process.exit(1);} else console.log('ok  ', m); };
const samplesIn = (p) => Buffer.from(p.data,'base64').length/2;
(async () => {
  const {hexStart, hexStop, state} = global.api;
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
  console.log('ALL PASSED'); process.exit(0);
})();
