// Original synthetic UI sounds. No samples or network dependencies. Node 20+.
import fs from 'node:fs';
import {fileURLToPath} from 'node:url';
const dir=fileURLToPath(new URL('./android/app/src/main/res/raw/',import.meta.url));
fs.mkdirSync(dir,{recursive:true});
const rate=48000;
// Mono remains phase-safe on TV and soundbar speakers. Partial parameters
// are delay (ms), frequency (Hz), gain, decay (ms), attack (ms), bend.
const cues={
  welcome:[670,.335,[
    [0,146.83,.44,130,9],[0,293.66,.52,129,5],
    [2,588,.085,64,6],[4,888,.033,32,7],
    [52,440,.32,147,11],[59,882,.036,95,9],
    [112,659.26,.33,121,7],[117,1323,.035,52,4],
    [138,553.9,.19,128,21],[142,660.65,.105,175,28],
    [168,293.66,.12,126,20],
  ]],
  // Existing vertical navigation cue.
  move:[54,.233,[
    [0,474,.48,9.1,1.15,.19],[0,801,.29,6.5,.85,.10],
    [.2,1627,.16,3.8,.6,.04],[.8,284,.38,10.2,1.7,.21],[1,580,.19,8.3,2.3,.07],
  ]],
  select:[164,.306,[
    [0,440,.4,26,1.7,.035],[.4,223,.29,27,3,.06],
    [1,902,.14,11,1.1,.03],[39,659.26,.42,27,2.9,.018],
    [41,1326,.064,15,2.6,.025],
  ]],
  back:[148,.251,[
    [0,493.88,.29,19,1.7,.035],[0,1004,.087,10,.97,.05],
    [30,329.63,.435,26,2.6,.05],[31,657,.11,15,1.8,.04],
    [32,164.81,.166,25,3.8,.05],
  ]],
};
function tone([length,level,parts]) {
  const out=new Float64Array(Math.round(rate*length/1000));
  let peak=0;
  for(let i=0;i<out.length;i++){
    const t=1000*i/rate;
    let v=0;
    for(const [delay,hz,amp,tail,attack,bend=.003] of parts){
      const u=t-delay;
      if(u<0) continue;
      const env=(1-Math.exp(-u/attack))*Math.exp(-u/tail);
      const phase=(u+4.5*bend*(1-Math.exp(-u/4.5)))*hz/1000;
      v+=amp*env*Math.sin(2*Math.PI*phase);
    }
    // A cosine taper takes each tail to silence with zero slope.
    const tail=Math.min(1, (out.length-i-1)/Math.min(out.length*.18,rate*.045));
    out[i]=v*(.5-.5*Math.cos(Math.PI*tail));
    peak=Math.max(peak,Math.abs(out[i]));
  }
  const pcm=Int16Array.from(out,v=>Math.round(32767*v*level/peak));
  if(pcm[0]!==0||pcm.at(-1)!==0||!peak||level>.4)throw Error('Invalid cue envelope');
  return pcm;
}
function save(path,data){
  const header=Buffer.alloc(44);header.write("RIFF");
  header.writeUInt32LE(data.byteLength+36,4);header.write("WAVEfmt ",8);
  header.writeUInt32LE(16,16);header.writeUInt16LE(1,20);header.writeUInt16LE(1,22);
  header.writeUInt32LE(rate,24);header.writeUInt32LE(rate*2,28);
  header.writeUInt16LE(2,32);header.writeUInt16LE(16,34);
  header.write('data',36);header.writeUInt32LE(data.byteLength,40);
  fs.writeFileSync(path,Buffer.concat([header,Buffer.from(data.buffer)]));
}
// Continuous-phase glides. Smooth attacks and tails avoid the broadband
// impact of very short decaying partials. The tab has a soft answering voice.
function glide(length, level, from, to, answer) {
  const out=new Float64Array(Math.round(rate*length/1000));
  const rise=answer?10:7;
  const fall=answer?31:22;
  const tau=answer?23:15;
  const smooth=x=>.5-.5*Math.cos(Math.PI*Math.max(0,Math.min(1,x)));
  let peak=0;
  for(let i=0;i<out.length;i++){
    const t=1000*i/rate;
    const cycles=(to*t+(from-to)*tau*(1-Math.exp(-t/tau)))/1000;
    const phase=2*Math.PI*cycles;
    const envelope=smooth(t/rise)*Math.exp(-t/fall);
    let v=envelope*(Math.sin(phase)+.105*Math.sin(phase*2.002)*Math.exp(-t/26));
    const u=t-(answer?22:9);
    if(u>0){
      const shimmer=2*Math.PI*(answer||to*1.5)*u/1000;
      v+=(answer ? .41 : .20)*smooth(u/13)*Math.exp(-u/(answer?31:18))*Math.sin(shimmer);
    }
    out[i]=v*smooth((out.length-1-i)/(rate*.026));
    peak=Math.max(peak,Math.abs(out[i]));
  }
  const pcm=Int16Array.from(out,v=>Math.round(32767*level*v/peak));
  if(!peak||pcm[0]||pcm.at(-1)||level>.25)throw Error('Invalid navigation cue');
  return pcm;
}
const sounds=Object.fromEntries(Object.entries(cues).map(([k,v])=>[k,tone(v)]));
Object.assign(sounds,{
  slide_right:glide(92,.108,604,740),
  slide_left:glide(92,.108,740,604),
  tab:glide(138,.146,675,855,1174.66),
  tab_left:glide(138,.146,855,650,987.77),
});
for(const [key,value] of Object.entries(sounds))save(dir+'rb_'+key+'.wav',value);

// At runtime SoundPool applies the same volume to the two mono outputs.
// Mix overlapping tails instead of truncating a cue at the next key down.
if(process.argv[2]){
  const demo=new Int16Array(4.2*rate);
  for(const [at,k,gain=.63] of [
    [.18,'slide_right'],[.53,'slide_right'],[.91,'slide_left'],
    [1.5,'tab'],[1.97,'tab_left'],
    [2.68,'slide_right'],[2.785,'slide_right',.44],[2.89,'slide_right',.32],
    [2.995,'slide_right',.32],[3.1,'slide_right',.32],
    [3.63,'slide_left'],
  ]){
    const start=Math.round(at*rate);
    sounds[k].forEach((v,i)=>{demo[start+i]+=Math.round(v*gain);});
  }
  save(process.argv[2],demo);
}
