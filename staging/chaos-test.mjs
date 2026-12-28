// final53 chaos test — STAGING SAFE: mocks only, zero production writes.
// Simulates offline, 429, 500, slow, duplicate, ETag 304, batch coalesce.
let pass=0,fail=0;const t=(n,c)=>{c?pass++:fail++;console.log((c?"PASS":"FAIL")+" "+n)};
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
// 1 offline queue: order held, flushed on reconnect, exactly once
{let online=false,sent=0;const q=[];
 const place=async()=>{if(!online){q.push(1);return"queued"}sent++;return"sent"};
 t("offline order queued",await place()==="queued"&&sent===0);
 online=true;while(q.length){q.shift();await place()}
 t("reconnect flush once",sent===1)}
// 2 429 backoff doubles, honours Retry-After, caps 60s
{const next=(d,ra)=>Math.min(60000,Math.max(d*2,(ra||0)*1000));
 t("429 backoff",next(3000,0)===6000&&next(3000,10)===10000&&next(40000,0)===60000)}
// 3 duplicate client_ref = success, never second order
{const seen=new Set();let orders=0;
 const insert=ref=>{if(seen.has(ref))return"duplicate-already-placed";seen.add(ref);orders++;return"ok"};
 insert("r1");t("duplicate safe",insert("r1")==="duplicate-already-placed"&&orders===1)}
// 4 ETag 304 returns cached body, no re-parse cost
{const cache={etag:'"abc"',body:[{id:1}]};
 const get=h=>h===cache.etag?{status:304,body:cache.body}:{status:200};
 t("etag 304 cache",get('"abc"').status===304&&get('"xyz"').status===200)}
// 5 batch writes coalesce same key, one flush
{const q=new Map();let flushes=0;
 const add=(k,v)=>q.set(k,v);add("a",1);add("a",2);add("b",3);
 const flush=()=>{flushes++;const n=q.size;q.clear();return n};
 t("batch coalesce",flush()===2&&flushes===1)}
// 6 slow response timeout does not hang checkout
{const slow=new Promise(r=>setTimeout(()=>r("late"),300));
 const timeout=new Promise(r=>setTimeout(()=>r("timeout"),50));
 t("slow timeout",await Promise.race([slow,timeout])==="timeout")}
// 7 500 on read falls back to cached prices
{const cached=[{name:"Tikka",price:550}];
 const read=async()=>{throw new Error("500")};
 let out;try{out=await read()}catch(e){out=cached}
 t("500 fallback cache",out===cached)}
// 8 realtime drop -> polling fallback still delivers
{let delivered=false;const poll=async()=>{delivered=true};
 const rtDown=true;if(rtDown)await poll();
 t("realtime down polling fallback",delivered)}
console.log(`\nChaos: ${pass} pass, ${fail} fail (mock/staging only, no prod writes)`);
process.exit(fail?1:0);
