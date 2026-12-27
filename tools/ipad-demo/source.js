/* Data source for the hosted iPad demo: the viewer's own Google calendars through
   their Claude connector, or sample events until it is connected. The page itself
   is the same file Home Assistant serves (custom_components/eink_calendar/web). */
{
'use strict';
const SERVER='Google Calendar',WEEKS=5,PALETTE=['#0b8043','#3f51b5','#c2482d','#8a5a00','#7b3f8c','#00707d','#a3264f','#4d6b1a'];
const pad=n=>String(n).padStart(2,'0'),iso=d=>`${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}`;
const day=s=>{const[y,m,d]=s.split('-').map(Number);return new Date(y,m-1,d)},plus=(s,n)=>{const d=day(s);d.setDate(d.getDate()+n);return iso(d)};
const saved={get(k,d){try{return JSON.parse(localStorage.getItem('walldemo.'+k))??d}catch{return d}},set(k,v){try{localStorage.setItem('walldemo.'+k,JSON.stringify(v))}catch{}}};
const TEXT={needs_reauth:'Google Calendar needs you to sign in again: Claude settings, Connectors.',server_not_connected:'Google Calendar isn’t connected to Claude. Add it in Claude settings, Connectors, then reload.',
  selection_required:'Choose which Google account to use in Claude settings, Connectors.',approval_required:'This needs your OK. Open the page in the Claude app or on claude.ai and allow Google Calendar.',
  blocked_by_policy:'Your organization doesn’t allow this page to use Google Calendar.',not_in_manifest:'This page isn’t allowed to use Google Calendar yet. Reload and allow it.',rate_limited:'Google asked for a short pause. Trying again soon.',server_unavailable:'Google Calendar didn’t answer. Trying again soon.'};
let mcp=null,ready,all=null,cache={},app;
const fail=e=>Object.assign(new Error(e?.message||'Failed'),{userMessage:TEXT[e?.code]||e?.message||'Something went wrong',code:e?.code});
const call=async(tool,input)=>{try{return(await mcp.callTool(SERVER,tool,input,{staleTime:0})).payload||{}}catch(e){throw fail(e)}};
const hash=t=>{let h=5381;for(let i=0;i<t.length;i++)h=(h*33^t.charCodeAt(i))>>>0;return h.toString(36)};

async function calendars(){
  if(all)return all;
  const list=(await call('list_calendars',{pageSize:250})).calendars||[];
  all=list.map((c,i)=>({id:c.id,name:(c.summary||c.id).trim(),color:PALETTE[i%PALETTE.length]}));
  const known=saved.get('chosen');
  if(!known||!known.some(id=>all.some(c=>c.id===id))){
    const mine=all.filter(c=>/family/i.test(c.id+c.name)||!/calendar\.google\.com$/.test(c.id));
    saved.set('chosen',(mine.length?mine:all.slice(0,3)).map(c=>c.id));
  }
  return all;
}
async function eventsOf(cal,from,to){
  const out=[];let token,role='';
  for(let n=0;n<8;n++){
    const p=await call('list_events',{calendarId:cal.id,startTime:from+'T00:00:00',endTime:to+'T00:00:00',pageSize:250,...(token&&{pageToken:token})});
    role=p.accessRole||role;out.push(...(p.events||[]));token=p.nextPageToken;if(!token)break;
  }
  return{role,events:out.filter(e=>e.status!=='cancelled'&&!(e.attendees||[]).some(a=>a.self&&a.responseStatus==='declined')).map(e=>{
    const whole=!!e.start?.date,a=whole?day(e.start.date):new Date(e.start?.dateTime),b=whole?day(e.end?.date||plus(e.start.date,1)):new Date(e.end?.dateTime||e.start?.dateTime);
    return{summary:(e.summary||'').trim()||'(busy)',start:whole?iso(a):a.toISOString(),end:whole?iso(b):b.toISOString(),all_day:whole,first:iso(a),last:b>a?iso(new Date(b-1)):iso(a),bar:whole||b-a>=864e5,
      tag:cal.name[0].toUpperCase(),calendars:[cal.id],bin:null,location:e.location||'',description:e.description||''}}).filter(e=>!isNaN(new Date(e.start)))};
}
function merge(lists){
  const seen=new Map();
  for(const e of lists.flat()){const k=[e.summary,e.start,e.end].join('|'),p=seen.get(k);if(!p)seen.set(k,{...e});else if(!p.calendars.includes(e.calendars[0])){p.calendars=[...p.calendars,...e.calendars];if(!p.tag.split('+').includes(e.tag))p.tag+='+'+e.tag}}
  return[...seen.values()].sort((a,b)=>a.first.localeCompare(b.first)||b.all_day-a.all_day||new Date(a.start)-new Date(b.start)||a.summary.localeCompare(b.summary));
}
function sampleWeather(today){
  const W=[['Sunny','sun',68,49,0],['Partly Sunny','partly',66,50,10],['Chance Rain Showers','rain',61,48,60],['Rain Likely','rain',58,46,80],['Mostly Cloudy','cloudy',62,45,15],['Patchy Fog','fog',65,46,null],['Sunny','sun',70,48,0]];
  return W.map(([short,icon,high,low,pop],i)=>({day:plus(today,i),short,icon,high,low,pop}));
}
function sampleHours(today){
  const now=new Date();now.setMinutes(0,0,0);const W=sampleWeather(today);
  return Array.from({length:60},(_,i)=>{const t=new Date(+now+i*36e5),h=t.getHours(),n=Math.round((day(iso(t))-day(today))/864e5),f=W[Math.min(n,6)],lift=(1+Math.cos((h-14)/12*Math.PI))/2,wet=f.pop>=50&&h>9&&h<21;
    return{start:t.toISOString(),temp:Math.round(f.low+(f.high-f.low)*lift),icon:wet?'rain':f.pop>=50?'cloudy':f.icon,short:wet?'Rain Likely':f.pop>=50?'Mostly Cloudy':h>6&&h<17?f.short:f.icon==='sun'?'Clear':f.short,pop:wet?Math.round(f.pop*(1-Math.abs(h-15)/14)):(f.pop||0)>=50?15:5,wind:3+Math.round(lift*7)}});
}
const sampleSun=today=>[-1,0,1,2].map(i=>{const k=plus(today,i);return{day:k,rise:k+'T06:49',set:`${k}T16:${50+i}`}});
function sampleEvents(from){
  const out=[],T=(n,h,m,len,summary,c,x={})=>{const a=day(plus(from,n));a.setHours(h,m);const b=new Date(+a+len*6e4);out.push({summary,start:a.toISOString(),end:b.toISOString(),all_day:false,first:iso(a),last:iso(new Date(b-1)),bar:false,tag:c[0].toUpperCase(),calendars:[c],bin:null,location:'',description:'',...x})};
  const A=(n,len,summary,c,x={})=>out.push({summary,start:plus(from,n),end:plus(from,n+len),all_day:true,first:plus(from,n),last:plus(from,n+len-1),bar:true,tag:(c||' ')[0].toUpperCase().trim(),calendars:c?[c]:[],bin:null,location:'',description:'',...x});
  for(let w=0;w<WEEKS;w++){const b=w*7;T(b+1,18,30,60,'Yoga','alex');T(b+2,16,0,45,'Piano lesson','sam');T(b+2,18,0,90,'Hockey practice','sam',{location:'Ice rink, side door'});A(b+3,1,'Trash','',{bin:'trash',bar:true});if(!(w%2))A(b+3,1,'Recycling','',{bin:'recycle'});T(b+5,18,30,60,'Pizza night','family')}
  for(const n of[2,16,30])T(n,8,0,240,'Street sweeping',' ',{bin:'sweep',calendars:[],tag:''});
  T(0,10,0,90,'Farmers market','family');for(let n=0;n<7;n++)if(n===new Date().getDay()||n===new Date().getDay()+1)T(n,17,30,45,'Swim lesson','sam',{location:'Aquatic Center, 200 Saxony Rd, Encinitas, CA 92024'});T(3,9,0,60,'Oil change','alex');T(6,9,0,75,'Soccer game','sam');T(6,18,30,150,'Dinner with friends','family');A(9,4,'Family trip','family');T(15,13,0,45,'Haircut','alex');T(17,15,30,30,'Parent-teacher conference','family');T(24,9,0,120,'Furnace service','alex');A(29,1,'No school','family');
  return out;
}
/* what Coriander would send */
let gone=new Set();
function sampleKitchen(today){
  const at=(n,h)=>{const a=day(plus(today,n));a.setHours(h,0);return a.toISOString()},meal=(n,title,h=18)=>({id:'m'+n+h,day:plus(today,n),at:at(n,h),title,open:true}),left=(n,title)=>({id:'c'+n,title,made:plus(today,-n),by:plus(today,4-n)});
  return{meals:[meal(0,'Weeknight Turkey Chili'),meal(1,'Sheet-Pan Salmon'),meal(2,'Breakfast Burritos',8),meal(2,'Pesto Pasta'),meal(4,'Tacos')],leftovers:[left(4,'Chicken Soup'),left(1,'Baked Ziti')].filter(c=>!gone.has(c.id)),received:new Date().toISOString(),
    shopping:[['Milk'],['Eggs'],['2 onions','Weeknight Turkey Chili'],['1 lb salmon','Sheet-Pan Salmon'],['Lemons','Sheet-Pan Salmon'],['Tortillas','Tacos'],['Basil','Pesto Pasta'],['Greek yogurt'],['Bananas'],['Paper towels'],['Coffee'],['Shredded cheese','Tacos']].map(([name,recipe=''])=>({name,recipe}))};
}
/* drive times, for events with an address */
const withLeave=e=>{const start=+new Date(e.start),min=/Saxony/.test(e.location)?22:0;if(!min||e.all_day||start<Date.now()||start>Date.now()+864e5)return e;return{...e,leave:{at:new Date(Math.floor((start-(min+10)*6e4)/3e5)*3e5).toISOString(),minutes:min}}};
async function build(start){
  const today=iso(new Date()),base=day(start||today);base.setDate(base.getDate()-base.getDay());const from=iso(base),to=plus(from,WEEKS*7);
  const d={name:'Demo',title:'',today,start:from,weeks:WEEKS,show_end:false,unit:'F',problems:[],photos:pictures.length||3,photo_error:'',photo_seconds:8,idle_minutes:5,quiet:null,battery:null,forecast:sampleWeather(today),hours:sampleHours(today),sun:sampleSun(today),alerts:[],recipe:cook,kitchen:sampleKitchen(today)};
  await ready;
  if(!mcp){Object.assign(d,{calendars:[['family','Family'],['alex','Alex'],['sam','Sam']].map(([id,name],i)=>({id,name,tag:name[0],color:PALETTE[i],can_add:true})),events:merge([[...sampleEvents(from),...added]]).map(withLeave),note:'Sample events and weather'})}
  else{
    const chosen=saved.get('chosen',[]),list=(await calendars()).filter(c=>saved.get('chosen',chosen).includes(c.id));
    const got=await Promise.all(list.map(c=>eventsOf(c,from,to).then(r=>(cache[c.id]=r,r)).catch(e=>{d.problems.push(c.name);if(!cache[c.id])cache[c.id]={role:'',events:[]};last=e;return cache[c.id]})));
    if(list.length&&d.problems.length===list.length)throw last;
    d.calendars=list.map((c,i)=>({...c,tag:c.name[0].toUpperCase(),can_add:/owner|writer/i.test(got[i].role)}));d.events=merge(got.map(g=>g.events));d.aside=' · weather is a sample';
  }
  d.version=hash(JSON.stringify(d));d.synced=new Date().toISOString();return d;
}
let cook=null,last=null,added=[],pictures=[],turn=0,panelData=null;
const RECIPE=id=>({id:'r'+id,title:'Weeknight Turkey Chili',note:'Double batch',text:'',pages:0,
  ingredients:['2 tablespoons olive oil','2 onions, chopped','4 cloves garlic, minced','2 pounds ground turkey','3 tablespoons chili powder','2 teaspoons cumin','2 (28 oz) cans crushed tomatoes','4 (15 oz) cans beans, drained','2 cups chicken broth','Salt, to taste'],
  steps:['Warm the oil in a large pot over medium heat. Cook the onions until soft, about 6 minutes, then stir in the garlic for 1 minute.','Add the turkey. Break it up with a spoon and cook until no pink is left, about 8 minutes.','Stir in the chili powder and cumin and cook for 1 minute.','Add the tomatoes, beans and broth. Bring to a boil, then lower the heat and simmer for 30 minutes, stirring now and then.','Taste, add salt, and serve with your favorite toppings.'],
  tips:[{kind:'temp',title:'Turkey',temp:'165°F',text:'Check the thickest part, away from the bone. Don’t rinse it raw: that spreads germs.'},{kind:'safety',title:'Leftovers',temp:'',text:'In the fridge within 2 hours. Eat within 4 days, reheated to 165°F.'},{kind:'cook',title:'Watch the garlic',temp:'',text:'It burns quickly and turns bitter. Thirty seconds to a minute is plenty.'}]});
/* sample pictures, drawn here, until the person picks their own */
function scene(n){
  const S=[['#263c6e','#f7b078',['#786082','#52426a','#2c2848','#141428']],['#78bee1','#ecf4f0',['#96bebe','#60968c','#366c5c','#183e34']],['#facd96','#fcecd2',['#dea078','#ba6c54','#82423c','#4a2428']]][n%3],c=document.createElement('canvas'),w=c.width=1600,h=c.height=1067,x=c.getContext('2d');
  const g=x.createLinearGradient(0,0,0,h);g.addColorStop(0,S[0]);g.addColorStop(1,S[1]);x.fillStyle=g;x.fillRect(0,0,w,h);x.fillStyle='#fff4d6';x.beginPath();x.arc(w*(.3+.2*n),h*.3,h*.09,0,7);x.fill();
  S[2].forEach((col,i)=>{x.fillStyle=col;x.beginPath();x.moveTo(0,h);for(let p=0;p<=w;p+=8)x.lineTo(p,h*(.5+.13*i)-h*.09*(Math.sin(p/w*5+i*2+n)+.5*Math.sin(p/w*13+i+n*3)));x.lineTo(w,h);x.fill()});
  return new Promise(r=>c.toBlob(b=>r(b),'image/jpeg',.9));
}
window.calendarSource={
  poll:30000,syncAfterAdd:true,
  data:start=>build(start),
  async add(ev){
    if(!mcp){const whole=ev.all_day,a=whole?day(ev.start):new Date(ev.start),b=whole?day(plus(ev.end,1)):new Date(ev.end);added.push({summary:ev.summary,start:whole?ev.start:a.toISOString(),end:whole?plus(ev.end,1):b.toISOString(),all_day:whole,first:iso(a),last:iso(new Date(b-1)),bar:whole,tag:ev.calendar[0].toUpperCase(),calendars:[ev.calendar],bin:null,location:ev.location||'',description:''});return}
    const local=t=>t.slice(0,19);
    await call('create_event',{calendarId:ev.calendar,summary:ev.summary,startTime:ev.all_day?ev.start+'T00:00:00':local(ev.start),endTime:ev.all_day?plus(ev.end,1)+'T00:00:00':local(ev.end),...(ev.all_day&&{allDay:true}),...(ev.location&&{location:ev.location}),notificationLevel:'NONE',timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone});
  },
  photos:async()=>[...(pictures.length?pictures.keys():[0,1,2])].sort(()=>Math.random()-.5).map(i=>'p'+i),
  photo:async id=>{const i=+id.slice(1),f=pictures[i];return{url:URL.createObjectURL(f||await scene(i)),taken:f?iso(new Date(f.lastModified)):''}},
  recipePage:async()=>URL.createObjectURL(await scene(1)),
  async recipeDone(){cook=null},
  async cookMeal(){cook=RECIPE(Date.now())},
  async leftoverGone(id){gone.add(id)},
  async wake(kind,shown){panelData=await build(null);return{hash:panelData.version,redraw:panelData.version!==shown,sleep_s:1800}},
  panel(){
    const{el,weeksOf,icon}=app,d=panelData,f=d.forecast[0];
    return el('div',{class:'ink'},el('header',{},el('h1',{},new Intl.DateTimeFormat('en-US',{weekday:'long',month:'long',day:'numeric',year:'numeric'}).format(day(d.today))),el('div',{class:'now'},icon(f.icon),el('span',{},`${f.high}° / ${f.low}°`),el('small',{},f.short))),
      el('section',{css:'flex:1;min-height:0;display:flex;flex-direction:column'},weeksOf(d,{ink:true,maxLanes:2})));
  },
  init(a){
    app=a;const{el}=a,pick=el('input',{type:'file',accept:'image/*',multiple:true,hidden:true,id:'pictures',onchange(){pictures=[...pick.files];if(pictures.length)a.screensaver()}});
    const more=el('button',{id:'more',onclick:open},'Demo options');document.getElementById('extra').append(more,pick);
    function open(){
      const dlg=document.getElementById('dlg'),chosen=new Set(saved.get('chosen',[])),row=(t,fn)=>el('button',{onclick:()=>{dlg.close();fn()}},t);
      dlg.replaceChildren(el('div',{class:'sheet'},el('h2',{},'Demo options'),
        el('span',{class:'fine'},mcp?'Showing your own Google calendars. New events show here within 30 seconds. The weather is a sample; the real NOAA forecast needs Home Assistant.':'Showing sample events. '+(why||'To see your own, open this page signed in to Claude with Google Calendar connected.')),
        el('div',{class:'row'},row('Photo screensaver',a.screensaver),row('Use my photos',()=>pick.click()),row('Send a sample recipe',()=>{cook=RECIPE(Date.now());a.load()}),row('Try a leave-by reminder',()=>{const d=new Date(Date.now()+42*6e4),e=new Date(+d+36e5);added.push({summary:'Dentist',start:d.toISOString(),end:e.toISOString(),all_day:false,first:iso(d),last:iso(e),bar:false,tag:'F',calendars:['family'],bin:null,location:'200 Saxony Rd, Encinitas, CA 92024',description:''});a.load()}),row('Finish a timer now',()=>a.startClock('egg',3000))),
        ...(mcp&&all?[el('b',{},'Calendars to show'),...all.map(c=>{const box=el('input',{type:'checkbox',checked:chosen.has(c.id)});box.addEventListener('change',()=>{box.checked?chosen.add(c.id):chosen.delete(c.id);saved.set('chosen',[...chosen])});return el('label',{class:'check'},box,c.name)})]:[]),
        el('div',{class:'row'},el('button',{class:'main',onclick:()=>{dlg.close();a.load()}},'Done'))));
      dlg.showModal();
    }
    // sample events first, so the screen is never blank; the real ones replace them
  },
};
let why='';
ready=(async()=>{
  if(!window.claude?.use)return;
  const wait=new Promise(r=>setTimeout(()=>r(null),6000)),use=window.claude.use('mcp').catch(()=>null);
  mcp=await Promise.race([use,wait]);
  if(!mcp)use.then(m=>{if(m){mcp=m;app?.load()}});
})();
}
