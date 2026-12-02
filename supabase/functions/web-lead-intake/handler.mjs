import {parseLead} from './parse.mjs';
const response=(status,body)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});
export async function equalKey(a,b){const encode=new TextEncoder(),[x,y]=await Promise.all([crypto.subtle.digest('SHA-256',encode.encode(a)),crypto.subtle.digest('SHA-256',encode.encode(b))]);let diff=0;const aa=new Uint8Array(x),bb=new Uint8Array(y);for(let i=0;i<aa.length;i++)diff|=aa[i]^bb[i];return diff===0}
export function createHandler({url,key,fetcher=fetch,waitUntil}){
 const rest=async(path,method='POST',data)=>{const r=await fetcher(url+'/rest/v1/'+path,{method,headers:{apikey:key,Authorization:'Bearer '+key,'Content-Type':'application/json',Prefer:'return=representation'},body:data===undefined?undefined:JSON.stringify(data)});if(!r.ok)throw Error('Errore salvataggio ('+r.status+')');return r.status===204?null:r.json()};
 return async req=>{
  if(req.method!=='POST')return response(405,{ok:false,error:'Solo POST'});
  try{
   const config=await rest('rpc/web_lead_intake_config');
   if(!config?.key||!await equalKey(new URL(req.url).searchParams.get('key')||'',config.key))return response(401,{ok:false});
   if(Number(req.headers.get('content-length'))>65536)return response(413,{ok:false,error:'Corpo troppo grande'});
   const reader=req.body?.getReader(),chunks=[];let size=0;if(reader)while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>65536){await reader.cancel();return response(413,{ok:false,error:'Corpo troppo grande'})}chunks.push(value)}
   const bytes=new Uint8Array(size);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length}
   const raw=new TextDecoder().decode(bytes),type=req.headers.get('content-type')||'',lead=parseLead(raw,type);
   // Preserve the exact received bytes even for malformed UTF-8 input.
   lead.payload.raw_base64=btoa(Array.from(bytes,b=>String.fromCharCode(b)).join(''));
   const forward=!!config.forward_url&&lead.stato!=='spam';if(forward)lead.zapier_esito='in attesa di inoltro';
   const saved=await rest('web_leads?select=id','POST',lead);const id=saved?.[0]?.id;if(!id)throw Error('Inserimento non confermato');
   if(forward){
    const task=(async()=>{let result;try{const r=await fetcher(config.forward_url,{method:'POST',headers:{'Content-Type':type},body:bytes,signal:AbortSignal.timeout(10000),redirect:'error'});result=r.ok?'inoltrato: HTTP '+r.status:'errore inoltro: HTTP '+r.status;await r.body?.cancel().catch(()=>{})}catch{result='errore inoltro: rete o timeout'}await rest('web_leads?id=eq.'+id,'PATCH',{zapier_esito:result})})();
    waitUntil(task.catch(()=>{console.error('web-lead-intake: impossibile registrare esito inoltro')}));
   }
   return response(200,{ok:true});
  }catch{console.error('web-lead-intake: ricezione non completata');return response(503,{ok:false,error:'Ricezione non completata, riprovare'})}
 };
}
