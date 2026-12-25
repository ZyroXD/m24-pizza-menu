/* ============================================================
   M24 Pizza — STAGING layer (staging1, on top of production final20)
   Production files are NOT changed by this file. It only loads on
   /staging/. Rules followed (WEBSITE.md + owner instruction):
   keep M24 colours/fonts, one clear action per section, errors next
   to the field saying how to fix it, max 2-3 effects per page,
   mobile + prefers-reduced-motion, never fake a result.

   What this adds:
   1. Feature flags (defaults below, local toggle panel, ?flag_x=1)
   2. Typed toast messages (Done / Problem / Note, not colour-only)
   3. Clear errors: server/network failures become "what happened +
      what to do now"; raw codes stay in the error log only
   4. Error tracking: local ring-buffer log, scrubbed, no PII,
      no external service and no fake DSN
   5. Payment screenshot: strict validation (see validateShot),
      preview, share-to-cashier, upload only when flag + endpoint
      are really configured (private bucket via Edge Function)
   6. Payment verification check: re-reads server status; a
      screenshot or "I have paid" tap NEVER marks an order Paid.
      Only cashier "Money received" — or a future merchant webhook
      whose signature is verified on the server — can do that.
   ============================================================ */
(function(){
"use strict";
var LS_FLAGS="m24_flags_staging", LS_ERR="m24_error_log_staging";
var DEFAULT_FLAGS={
 staging_safe_mode:true,   /* block writes to the live DB from staging */
 payment_screenshot:true,  /* show + validate the screenshot field */
 screenshot_upload:false,  /* real upload: needs SQL + Edge Function */
 error_tracking:true,
 clear_errors:true,
 toast_types:true,
 webhook_verify:true       /* "Check payment status" server re-read */
};
function readJSON(k,d){try{var v=JSON.parse(localStorage.getItem(k));return v==null?d:v}catch(e){return d}}
var flags=Object.assign({},DEFAULT_FLAGS,readJSON(LS_FLAGS,{}));
try{
 var q=new URLSearchParams(location.search);
 Object.keys(DEFAULT_FLAGS).forEach(function(k){
  var v=q.get("flag_"+k);
  if(v==="1"||v==="true")flags[k]=true;
  if(v==="0"||v==="false")flags[k]=false;
 });
}catch(e){}
window.M24_FLAGS=flags;
window.M24_STAGING_CONFIG=window.M24_STAGING_CONFIG||{
 /* Set ONLY after supabase/02-rls-storage-webhook.sql is run AND the
    payment-screenshot Edge Function is deployed. Example shape:
    "https://<project>.supabase.co/functions/v1/payment-screenshot"
    No secret ever goes here — the function holds it server-side. */
 screenshotEndpoint:""
};
function flag(k){return !!flags[k]}
window.m24Flag=flag;

/* ---------- error tracking (local, scrubbed) ---------- */
function scrub(s){
 return String(s==null?"":s)
  .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g,"[email]")
  .replace(/(\+?92|0)3\d{2}[-\s]?\d{7}/g,"[phone]")
  .replace(/m24-[A-Za-z0-9-]{8,}/g,"[order-ref]")
  .replace(/Bearer\s+[A-Za-z0-9._-]+/gi,"Bearer [token]")
  .slice(0,500);
}
function logError(kind,message,extra){
 if(!flag("error_tracking"))return;
 try{
  var log=readJSON(LS_ERR,[]);
  log.push({at:new Date().toISOString(),kind:String(kind||"error").slice(0,40),
   message:scrub(message),extra:scrub(extra||""),
   view:(document.body&&document.body.dataset.view)||"",staging:"staging1"});
  if(log.length>50)log=log.slice(log.length-50);
  localStorage.setItem(LS_ERR,JSON.stringify(log));
 }catch(e){}
}
window.m24LogError=logError;
window.addEventListener("error",function(e){
 logError("window",e.message||"Script error",(e.filename||"")+":"+(e.lineno||""));
});
window.addEventListener("unhandledrejection",function(e){
 var r=e.reason;logError("promise",r&&r.message||r||"Unhandled rejection");
});

/* ---------- clear errors ---------- */
function friendlyError(err,context){
 var raw=String((err&&err.message)||err||"");
 var status=err&&err.status;
 if(!flag("clear_errors"))return raw||"Something went wrong. Try again.";
 if(/staging safe mode/i.test(raw))return raw;
 if(/offline|network|timed out|failed to fetch/i.test(raw))
  return "No connection. Check internet, then tap again. Nothing was sent.";
 if(status===429||/rate.?limit|too many/i.test(raw))
  return "Too many tries. Wait 1 minute, then tap again.";
 if(status===401||status===403||/jwt|permission|row-level|rls|not authorized|invalid login/i.test(raw))
  return "Sign-in problem. Sign in again with the staff/owner email, then try again.";
 if(status===404||/PGRST202|could not find the function|function .* does not exist/i.test(raw))
  return "This staging feature is not switched on in the database yet. Run the staging SQL file, then try again.";
 if(status===413||/too large|payload/i.test(raw))
  return "File is too large. Choose a screenshot under 3 MB.";
 if(/waiting orders/i.test(raw))
  return "Kitchen already has 5 waiting orders for this table. Ask kitchen to clear test orders, then order again. Your cart is safe.";
 if(/unknown menu item/i.test(raw))
  return "One item could not be checked against the menu. Remove it and try again.";
 if(status>=500)
  return "Server problem. Wait a few seconds and tap again. If it repeats, tell the owner the time it happened.";
 if(context==="payment")
  return "Payment claim did not reach the cashier. Check internet and tap I have paid again. Payment is NOT confirmed yet.";
 if(context==="order")
  return "Order did not reach the kitchen. Check internet and tap Place order again. Your cart is safe.";
 return raw&&raw.length<160?raw:"Something went wrong. Tap again. If it repeats, screenshot this message for the owner.";
}
window.m24FriendlyError=friendlyError;

/* Wrap DB.rest so every server failure is logged + made clear once,
   instead of each screen inventing its own wording. */
if(typeof DB!=="undefined"&&DB.rest&&!DB._stagingWrapped){
 DB._stagingWrapped=true;
 var _rest=DB.rest.bind(DB);
 DB.rest=async function(path,opts,timeoutMs){
  try{return await _rest(path,opts,timeoutMs)}
  catch(e){
   logError("db",e.message||e,"path="+String(path).split("?")[0]+" status="+(e.status||""));
   var f=new Error(friendlyError(e));
   f.status=e.status;f.retryAfter=e.retryAfter;f.rawMessage=e.message;
   throw f;
  }
 };
 /* Staging safe mode: staging points at the SAME Supabase project
    (there is no second database yet), so writes are blocked by
    default. Reads still work. Turn safe mode off in the STAGING
    panel only for a labelled test order. */
 var writeMethods=["createOrder","paymentClaim","serviceRequest","updateStatus","updatePrice"];
 writeMethods.forEach(function(m){
  if(typeof DB[m]!=="function")return;
  var orig=DB[m].bind(DB);
  DB[m]=async function(){
   if(flag("staging_safe_mode")){
    var msg="Staging safe mode: this test page did not write to the live database. Open STAGING (top bar) and turn safe mode off only for a labelled test.";
    logError("safe-mode",m+" blocked");
    throw new Error(msg);
   }
   if(m==="createOrder"&&arguments[0]&&arguments[0].name&&!/^TEST STAGING/i.test(arguments[0].name))
    arguments[0].name="TEST STAGING — "+arguments[0].name;
   return orig.apply(null,arguments);
  };
 });
}

/* ---------- typed toasts (audit of existing toast) ----------
   Existing toast() already queues, dedupes and pill-alerts. Audit
   fixes: type + text label, errors interrupt and stay longer,
   aria-live assertive for errors, queue capped so a burst of
   alerts cannot bury the screen, every error is logged. */
var _toast=typeof toast==="function"?toast:null;
var toastQueue=[],toastBusy=false,toastTimer=null;
function toastType(msg,type){
 if(type)return type;
 var m=String(msg).toLowerCase();
 if(/could not|failed|error|not confirmed|rolled back|locked|short by|must be|enter |tap a star|already pending|no active|not found|copy failed|blocked/.test(m))return "error";
 if(/pending|waiting|offline|demo pin only|placeholder/.test(m))return "warn";
 if(/paid|sent|added|copied|signed in|unlocked|ready|confirmed|saved|downloaded|on$|back online/.test(m))return "success";
 return "info";
}
function pumpTypedToast(){
 if(toastBusy||!toastQueue.length)return;
 var item=toastQueue.shift(),t=document.getElementById("toast");
 if(!t){toastBusy=false;return}
 toastBusy=true;
 var label=item.type==="error"?"Problem: ":item.type==="success"?"Done: ":item.type==="warn"?"Note: ":"";
 t.textContent=label+item.msg;
 t.className="toast on"+(flag("toast_types")?" t-"+item.type:"");
 t.setAttribute("role",item.type==="error"?"alert":"status");
 t.setAttribute("aria-live",item.type==="error"?"assertive":"polite");
 toastTimer=setTimeout(function(){
  t.classList.remove("on");
  toastTimer=setTimeout(function(){toastBusy=false;pumpTypedToast()},300);
 },item.ms);
}
window.toast=function(msg,type){
 msg=String(msg).replace(/[\u{1F300}-\u{1FAFF}\u2600-\u27BF]/gu,"").replace(/\s+/g," ").trim();
 if(!msg)return;
 var ty=toastType(msg,type);
 if(ty==="error")logError("toast",msg);
 var last=toastQueue[toastQueue.length-1];
 if(last&&last.msg===msg)return; /* dedupe */
 if(ty==="error"){toastQueue=[{msg:msg,type:ty,ms:6500}];
  /* errors preempt a showing toast, never wait behind it */
  if(toastBusy){clearTimeout(toastTimer);toastBusy=false}}
 else{
  toastQueue.push({msg:msg,type:ty,ms:ty==="warn"?3400:2300});
  if(toastQueue.length>3)toastQueue=toastQueue.slice(toastQueue.length-3);
 }
 pumpTypedToast();
};
window.toastError=function(msg){
 var clear=friendlyError(new Error(String(msg)));
 logError("toastError",msg);
 window.toast(clear,"error");
 var b=document.getElementById("orderStatus");
 if(b){b.textContent="Problem: "+clear;b.style.display="block";
  if(b.scrollIntoView)b.scrollIntoView({block:"nearest",behavior:"smooth"})}
};

/* ---------- payment screenshot validation ----------
   Extension alone is not trusted, MIME alone is not trusted:
   extension whitelist + MIME whitelist + magic bytes + real image
   decode + size/dimension limits, then re-encode to JPEG (strips
   EXIF/location and any appended payload). SVG is rejected by
   name, type AND content — it can carry script. */
var SHOT_MAX=3*1024*1024, SHOT_MIN=5*1024;
var SHOT_TYPES={
 jpg:{mime:"image/jpeg",kind:"jpeg"},jpeg:{mime:"image/jpeg",kind:"jpeg"},
 png:{mime:"image/png",kind:"png"},webp:{mime:"image/webp",kind:"webp"}
};
function shotKindFromBytes(b){
 if(b.length>=3&&b[0]===0xFF&&b[1]===0xD8&&b[2]===0xFF)return "jpeg";
 if(b.length>=8&&b[0]===0x89&&b[1]===0x50&&b[2]===0x4E&&b[3]===0x47)return "png";
 if(b.length>=12&&b[0]===0x52&&b[1]===0x49&&b[2]===0x46&&b[3]===0x46&&
    b[8]===0x57&&b[9]===0x45&&b[10]===0x42&&b[11]===0x50)return "webp";
 return null;
}
async function validateShot(file){
 if(!file)return{ok:false,error:"Choose a screenshot first."};
 var name=String(file.name||"");
 var parts=name.toLowerCase().split(".");
 var ext=parts.length>1?parts[parts.length-1]:"";
 if(parts.length>2&&SHOT_TYPES[parts[parts.length-2]])
  return{ok:false,error:"File name has a double extension. Rename it to one ending, like payment.jpg, then choose it again."};
 if(ext==="svg"||file.type==="image/svg+xml")
  return{ok:false,error:"SVG files are not allowed. Take a normal screenshot (JPG or PNG) and choose that."};
 var spec=SHOT_TYPES[ext];
 if(!spec)
  return{ok:false,error:"Only JPG, PNG or WebP screenshots are allowed. This file ends in ."+(ext||"?")+" — choose a screenshot image instead."};
 if(file.type&&file.type!==spec.mime)
  return{ok:false,error:"File type does not match its name. Choose the original screenshot from your gallery."};
 if(file.size>SHOT_MAX)
  return{ok:false,error:"Screenshot is "+(file.size/1048576).toFixed(1)+" MB. Limit is 3 MB — crop it or choose a smaller screenshot."};
 if(file.size<SHOT_MIN)
  return{ok:false,error:"File is too small to be a payment screenshot. Choose the full screenshot."};
 var head=new Uint8Array(await file.slice(0,16).arrayBuffer());
 var textHead=new TextDecoder().decode(head).trim().toLowerCase();
 if(textHead.indexOf("<svg")===0||textHead.indexOf("<?xml")===0||textHead.indexOf("<!doctype")===0||textHead.indexOf("<html")===0)
  return{ok:false,error:"This is not a photo screenshot. SVG/HTML files are not allowed — choose a JPG or PNG screenshot."};
 var kind=shotKindFromBytes(head);
 if(kind!==spec.kind)
  return{ok:false,error:"File content does not match its name. Choose the original screenshot from your gallery."};
 /* Real decode + dimensions, then re-encode clean JPEG. */
 var bmp;
 try{
  if(window.createImageBitmap)bmp=await createImageBitmap(file);
  else throw new Error("no-bitmap");
 }catch(e){
  return{ok:false,error:"Phone could not open this image. Choose a JPG or PNG screenshot."};
 }
 var w=bmp.width,h=bmp.height;
 if(w<200||h<200){if(bmp.close)bmp.close();
  return{ok:false,error:"Screenshot is too small to read ("+w+"×"+h+"). Choose the full screenshot."};}
 if(w>8000||h>8000){if(bmp.close)bmp.close();
  return{ok:false,error:"Image is too large. Crop the payment part and choose it again."};}
 var scale=Math.min(1,1600/Math.max(w,h));
 var cv=document.createElement("canvas");
 cv.width=Math.round(w*scale);cv.height=Math.round(h*scale);
 cv.getContext("2d").drawImage(bmp,0,0,cv.width,cv.height);
 if(bmp.close)bmp.close();
 var blob=await new Promise(function(res){cv.toBlob(res,"image/jpeg",0.85)});
 if(!blob)return{ok:false,error:"Could not prepare the screenshot. Try a JPG screenshot."};
 if(blob.size>SHOT_MAX)return{ok:false,error:"Prepared screenshot is still over 3 MB. Crop it and try again."};
 var clean=new File([blob],"m24-payment-screenshot.jpg",{type:"image/jpeg"});
 return{ok:true,file:clean,width:cv.width,height:cv.height,
  originalName:name.slice(0,80),originalBytes:file.size,bytes:blob.size};
}
window.m24ValidateScreenshot=validateShot;

/* Per-order checked screenshot, memory only. Never localStorage:
   payment images must not sit in browser storage. */
var shotByOrder={};
function shotHTML(o){
 if(!flag("payment_screenshot")||o.paid)return "";
 var id="shot-"+o.no;
 return '<div class="shotBox" data-shot-for="'+o.no+'">'
  +'<h5>Payment screenshot (optional)</h5>'
  +'<p>Attach the JazzCash/Easypaisa screenshot to help the cashier find your payment. '
  +'Screenshot alone is not proof — cashier still checks the account.</p>'
  +'<label for="'+id+'">Choose screenshot — JPG, PNG or WebP, max 3 MB</label>'
  +'<input type="file" id="'+id+'" accept="image/jpeg,image/png,image/webp" '
  +'aria-describedby="'+id+'-err" onchange="m24ShotChosen('+o.no+',this)">'
  +'<div class="shotErr" id="'+id+'-err" role="alert"></div>'
  +'<div class="shotOk" id="'+id+'-ok"></div>'
  +'<div class="shotBtns" id="'+id+'-btns"></div>'
  +(flag("webhook_verify")&&o.payment&&o.payment.state==="pending"
    ?'<div class="verifyState" id="verify-'+o.no+'"></div>'
     +'<div class="shotBtns"><button type="button" class="secondary" onclick="m24VerifyPayment('+o.no+',this)">Check payment status</button></div>'
    :"")
  +'</div>';
}
function shotEls(no){
 return{err:document.getElementById("shot-"+no+"-err"),
  ok:document.getElementById("shot-"+no+"-ok"),
  btns:document.getElementById("shot-"+no+"-btns")};
}
window.m24ShotChosen=async function(no,input){
 var els=shotEls(no),file=input.files&&input.files[0];
 if(els.err){els.err.className="shotErr";els.err.textContent=""}
 if(els.ok){els.ok.className="shotOk";els.ok.innerHTML=""}
 if(els.btns)els.btns.innerHTML="";
 delete shotByOrder[no];
 if(!file)return;
 var r;
 try{r=await validateShot(file)}
 catch(e){r={ok:false,error:friendlyError(e)}}
 if(!r.ok){
  logError("screenshot-rejected",r.error,"name="+scrub(file.name)+" size="+file.size+" type="+file.type);
  if(els.err){els.err.textContent=r.error;els.err.className="shotErr on"}
  input.value=""; /* clear bad file so same-name retry still fires */
  window.toast(r.error,"error");
  return;
 }
 shotByOrder[no]=r;
 var url=URL.createObjectURL(r.file);
 if(els.ok){
  els.ok.innerHTML='<img alt="Your payment screenshot preview" width="84" height="84" src="'+url+'">'
   +'<div><b>Screenshot checked.</b><br>'+r.width+"×"+r.height+" · "
   +Math.max(1,Math.round(r.bytes/1024))+" KB · JPG<br>"
   +"Location/photo data removed. Not sent yet.</div>";
  els.ok.className="shotOk on";
 }
 if(els.btns){
  els.btns.innerHTML=
   '<button type="button" onclick="m24ShotShare('+no+')">Share screenshot to cashier</button>'
   +'<button type="button" class="secondary" onclick="m24ShotUpload('+no+',this)">Send screenshot</button>'
   +'<button type="button" class="secondary" onclick="m24ShotRemove('+no+')">Remove</button>';
 }
 window.toast("Screenshot checked — share or send it to the cashier","success");
};
window.m24ShotRemove=function(no){
 delete shotByOrder[no];
 var input=document.getElementById("shot-"+no);
 if(input)input.value="";
 var els=shotEls(no);
 if(els.ok){els.ok.className="shotOk";els.ok.innerHTML=""}
 if(els.btns)els.btns.innerHTML="";
 if(els.err){els.err.className="shotErr";els.err.textContent=""}
 window.toast("Screenshot removed","info");
};
window.m24ShotShare=async function(no){
 var r=shotByOrder[no];
 if(!r){window.toast("Choose a screenshot first","error");return}
 var o=(typeof orders==="function"?orders():[]).find(function(x){return x.no===no});
 var text="M24 Pizza payment screenshot — Order #"+no
  +(o?" · "+(o.type==="delivery"?"Delivery":"Table "+o.table)+" · Rs "+Number(o.total||0).toLocaleString("en-PK"):"")
  +". Please check the account and confirm.";
 try{
  if(navigator.canShare&&navigator.canShare({files:[r.file]})){
   await navigator.share({files:[r.file],title:"M24 payment screenshot",text:text});
   window.toast("Screenshot shared — cashier still checks the account","success");
   return;
  }
  throw new Error("share-unsupported");
 }catch(e){
  if(e&&e.name==="AbortError")return;
  logError("screenshot-share",e.message||e);
  window.toast("This browser cannot share the file. Send the screenshot on WhatsApp yourself, with order #"+no+".","warn");
 }
};
window.m24ShotUpload=async function(no,btn){
 var r=shotByOrder[no];
 if(!r){window.toast("Choose a screenshot first","error");return}
 var endpoint=window.M24_STAGING_CONFIG.screenshotEndpoint;
 if(!flag("screenshot_upload")||!endpoint){
  /* Honest state: validation works, private upload is not live
     until the SQL bucket + Edge Function are deployed and the
     flag is turned on. Never claim it was sent. */
  window.toast("Upload is not switched on yet. Use Share screenshot to cashier — payment is confirmed only after cashier checks the account.","warn");
  logError("screenshot-upload","blocked: flag/endpoint not configured");
  return;
 }
 if(flag("staging_safe_mode")){
  window.toast("Staging safe mode: screenshot was not uploaded. Turn safe mode off in STAGING only for a labelled test.","warn");
  return;
 }
 var o=(typeof orders==="function"?orders():[]).find(function(x){return x.no===no});
 if(btn){btn.disabled=true;btn.textContent="Sending…"}
 try{
  var fd=new FormData();
  fd.append("file",r.file);
  fd.append("order_no",String(no));
  if(o&&typeof orderClientRef==="function")fd.append("client_ref",orderClientRef(o)||"");
  var res=await fetch(endpoint,{method:"POST",body:fd,
   headers:{"apikey":CONFIG.supabase.anonKey,
    "Authorization":"Bearer "+CONFIG.supabase.anonKey}});
  var data=await res.json().catch(function(){return{}});
  if(!res.ok||data.ok!==true){
   var e=new Error(data.error||("Upload failed "+res.status));e.status=res.status;throw e;
  }
  window.toast("Screenshot sent to cashier — payment pending until account is checked","success");
 }catch(e){
  logError("screenshot-upload",e.message||e);
  window.toast(friendlyError(e,"payment"),"error");
 }finally{
  if(btn){btn.disabled=false;btn.textContent="Send screenshot"}
 }
};

/* ---------- payment verification (webhook-ready) ----------
   Today there is NO JazzCash/Easypaisa merchant webhook, so there
   is nothing to verify a signature against — inventing one would
   be fake. Verification = re-read the server order state and
   compare amount/provider/request. Paid only appears after
   cashier confirmation. The signed-webhook path is prepared in
   supabase/functions/payment-webhook (server-side HMAC check,
   secret in function env, idempotent event table). */
window.m24VerifyPayment=async function(no,btn){
 var box=document.getElementById("verify-"+no);
 var o=(typeof orders==="function"?orders():[]).find(function(x){return x.no===no});
 if(!o){window.toast("Order not found on this phone","error");return}
 if(btn){btn.disabled=true;btn.textContent="Checking…"}
 try{
  if(typeof DB==="undefined"||!DB.fetchOrderStatus)throw new Error("Status check unavailable");
  var data=await DB.fetchOrderStatus(o);
  if(!data)throw new Error("Order not found on server yet");
  var pay=data.payment||o.payment||{};
  var amount=pay.amount!=null?+pay.amount:+data.total;
  var lines=[];
  if(data.paid)lines.push("Paid confirmed by cashier. Thank you!");
  else if(pay.state==="pending")
   lines.push("Pending: cashier has your claim"
    +(pay.provider?" ("+(pay.provider==="easypaisa"?"Easypaisa":"JazzCash")+")":"")
    +". This is not Paid yet.");
  else lines.push("No payment claim on server yet. Pay, then tap I have paid.");
  if(isFinite(amount)&&amount!==+o.total)
   lines.push("Amount on server is Rs "+amount.toLocaleString("en-PK")
    +", bill is Rs "+Number(o.total).toLocaleString("en-PK")+" — cashier must check this difference.");
  if(pay.requestId||pay.request_id)lines.push("Request ID: "+(pay.requestId||pay.request_id));
  if(box)box.textContent=lines.join(" ");
  window.toast(lines[0],data.paid?"success":"warn");
  if(typeof pollActiveOrderStatus==="function")pollActiveOrderStatus(true);
 }catch(e){
  logError("verify-payment",e.message||e);
  var msg=friendlyError(e,"payment");
  if(box)box.textContent=msg;
  window.toast(msg,"error");
 }finally{
  if(btn){btn.disabled=false;btn.textContent="Check payment status"}
 }
};

/* Inject screenshot + verify UI into the existing bill box without
   changing production customerBillHTML. */
if(typeof customerBillHTML==="function"){
 var _bill=customerBillHTML;
 window.customerBillHTML=function(o){
  var html=_bill(o);
  if(!html||o.paid)return html;
  return html.replace(/<\/div>\s*$/,shotHTML(o)+"</div>");
 };
 /* customerBillHTML is a global function declaration; ticketHTML
    calls it by name, so rebinding the global is enough. */
 try{customerBillHTML=window.customerBillHTML}catch(e){}
}

/* ---------- staging banner + flags panel ---------- */
var FLAG_LABELS={
 staging_safe_mode:["Staging safe mode","On = no writes to live database from this test page"],
 payment_screenshot:["Payment screenshot field","Show + validate screenshot in bill box"],
 screenshot_upload:["Screenshot upload","Needs private bucket SQL + Edge Function first"],
 error_tracking:["Error tracking (this phone)","Local scrubbed log, no external service"],
 clear_errors:["Clear error messages","What happened + what to do now"],
 toast_types:["Toast types","Done / Problem / Note labels"],
 webhook_verify:["Check payment status","Re-read server payment state"]
};
function buildStagingUI(){
 var bar=document.createElement("div");
 bar.className="stagingBar";bar.setAttribute("role","region");bar.setAttribute("aria-label","Staging");
 bar.innerHTML="<b>STAGING</b><span>Test page only — production final20 unchanged"
  +(flag("staging_safe_mode")?" · safe mode ON (no live writes)":" · safe mode OFF (writes go to live DB)")+"</span>"
  +'<button type="button" id="stagingFlagsBtn" aria-expanded="false">Flags</button>';
 document.body.appendChild(bar);
 var panel=document.createElement("section");
 panel.className="stagingPanel";panel.id="stagingPanel";panel.hidden=true;
 panel.setAttribute("aria-label","Staging feature flags");
 panel.innerHTML="<h2>Staging feature flags</h2>"
  +"<p>Flags change this phone only. Production is not changed. "
  +"Screenshot upload stays off until the private bucket SQL and Edge Function are deployed.</p>"
  +Object.keys(DEFAULT_FLAGS).map(function(k){
    return '<div class="flagRow"><div><b>'+FLAG_LABELS[k][0]+"</b><small>"
     +FLAG_LABELS[k][1]+'</small></div>'
     +'<button type="button" data-flag="'+k+'" aria-pressed="'+!!flags[k]+'">'
     +(flags[k]?"On":"Off")+"</button></div>";
   }).join("")
  +'<div class="panelBtns">'
  +'<button type="button" id="stagingErrBtn">Show error log</button>'
  +'<button type="button" id="stagingErrCopy">Copy error log</button>'
  +'<button type="button" id="stagingErrClear">Clear error log</button>'
  +'<button type="button" id="stagingClose">Close</button></div>'
  +'<pre id="stagingErrOut" hidden></pre>';
 document.body.appendChild(panel);
 var btn=document.getElementById("stagingFlagsBtn");
 btn.addEventListener("click",function(){
  panel.hidden=!panel.hidden;
  btn.setAttribute("aria-expanded",String(!panel.hidden));
 });
 document.getElementById("stagingClose").addEventListener("click",function(){
  panel.hidden=true;btn.setAttribute("aria-expanded","false");btn.focus();
 });
 panel.querySelectorAll("[data-flag]").forEach(function(b){
  b.addEventListener("click",function(){
   var k=b.getAttribute("data-flag");
   flags[k]=!flags[k];
   try{localStorage.setItem(LS_FLAGS,JSON.stringify(flags))}catch(e){}
   b.setAttribute("aria-pressed",String(!!flags[k]));
   b.textContent=flags[k]?"On":"Off";
   window.toast(FLAG_LABELS[k][0]+" "+(flags[k]?"on":"off")
    +" — reload staging to apply everywhere","info");
   if(k==="staging_safe_mode")setTimeout(function(){location.reload()},700);
  });
 });
 var out=document.getElementById("stagingErrOut");
 document.getElementById("stagingErrBtn").addEventListener("click",function(){
  var log=readJSON(LS_ERR,[]);
  out.hidden=false;
  out.textContent=log.length?log.map(function(x){
   return x.at+" ["+x.kind+"] "+x.message+(x.extra?" — "+x.extra:"");
  }).join("\n"):"No errors logged on this phone yet.";
 });
 document.getElementById("stagingErrCopy").addEventListener("click",async function(){
  try{await navigator.clipboard.writeText(JSON.stringify(readJSON(LS_ERR,[]),null,1));
   window.toast("Error log copied","success");}
  catch(e){window.toast("Copy failed — open Show error log and screenshot it","error")}
 });
 document.getElementById("stagingErrClear").addEventListener("click",function(){
  try{localStorage.removeItem(LS_ERR)}catch(e){}
  out.hidden=false;out.textContent="Error log cleared.";
  window.toast("Error log cleared","success");
 });
}
if(document.body)buildStagingUI();
else document.addEventListener("DOMContentLoaded",buildStagingUI);
})();
