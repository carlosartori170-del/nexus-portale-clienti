const forms={'form lp':'landing','richiesta e-commerce':'sito_ecommerce','richiesta outsourcing':'sito_outsourcing','request en e-commerce':'sito_en'};
const str=v=>Array.isArray(v)?v.map(str).filter(Boolean).join(', '):v==null?'':typeof v==='object'?JSON.stringify(v):String(v).trim();
export function phone(value){let s=str(value).replace(/[\s().\-/]/g,'');if(s.startsWith('00'))s='+'+s.slice(2);if(/^\d{10}$/.test(s))s='+39'+s;return s}
function host(value){try{return new URL(value).hostname.toLowerCase()}catch{return ''}}
export function channel(r){const source=str(r.utm_source).toLowerCase(),medium=str(r.utm_medium).toLowerCase(),ref=host(r.referrer);if(r.gclid||(source==='google'&&['cpc','ppc','paid'].includes(medium)))return 'Google Ads';if(r.fbclid||['facebook','instagram','fb','ig','meta'].includes(source))return 'Meta Ads';if(source)return 'Campagna: '+r.utm_source;if(/(^|\.)(google\.[a-z.]+|bing\.com|duckduckgo\.com|yahoo\.[a-z.]+)$/.test(ref))return 'Ricerca organica';if(/(^|\.)linkedin\.com$/.test(ref))return 'LinkedIn';if(ref&&ref!=='nexus-srl.it'&&!ref.endsWith('.nexus-srl.it'))return 'Referral';return 'Diretto / sconosciuto'}
export function parseLead(raw,type){
 let parsed,error='',fields=new Map(),meta=new Map(),formName='',formId='';
 try{
  if(type.toLowerCase().includes('application/json')){
   parsed=JSON.parse(raw);if(!parsed||Array.isArray(parsed)||typeof parsed!=='object')throw Error('Oggetto JSON atteso');
   formName=str(parsed.form?.name??parsed['form[name]']);formId=str(parsed.form?.id??parsed['form[id]']);
   for(const [id,f] of Object.entries(parsed.fields||{})){if(f&&typeof f==='object')fields.set(id,{value:f.value??f.raw_value,type:f.type})}
   for(const [id,v] of Object.entries(parsed.meta||{}))meta.set(id,v?.value??v);
   for(const [key,value] of Object.entries(parsed)){let m=key.match(/^fields\[([^\]]+)\]\[(value|raw_value|type)\](?:\[\])?$/);if(m){const f=fields.get(m[1])||{};f[m[2]==='raw_value'?'raw':m[2]]=value;fields.set(m[1],f)}m=key.match(/^meta\[([^\]]+)\]\[value\]$/);if(m)meta.set(m[1],value)}
  }else if(type.toLowerCase().includes('application/x-www-form-urlencoded')){
   const params=new URLSearchParams(raw);if(!raw.includes('='))throw Error('Corpo urlencoded non valido');parsed=Object.fromEntries(params);formName=params.get('form[name]')||'';formId=params.get('form[id]')||'';
   for(const key of new Set(params.keys())){let m=key.match(/^fields\[([^\]]+)\]\[(value|raw_value|type)\](?:\[\])?$/);if(m){const f=fields.get(m[1])||{};const values=params.getAll(key);f[m[2]==='raw_value'?'raw':m[2]]=values.length===1?values[0]:values;fields.set(m[1],f)}m=key.match(/^meta\[([^\]]+)\]\[value\]$/);if(m)meta.set(m[1],params.get(key))}
  }else throw Error('Content-Type non supportato');
 }catch(e){error=e.message;parsed=parsed||null}
 const field=id=>{const f=fields.get(id);return f&&f.type!=='step'?str(f.value??f.raw):''},origine=forms[formName.trim().toLowerCase()]||'manuale',out=origine==='sito_outsourcing',p=out?'o_':'',spam=!!(field('hp')||field('o_hp'));
 const r={origine,form_name:formName,nome:origine==='landing'?[field('Nome'),field('Cognome')].filter(Boolean).join(' '):field(p+'name'),azienda:field(p+'azienda'),email:field(p+'email').toLowerCase(),telefono_originale:field(p+'telefono'),sito_web:field('sito'),settore:field(p+'settore'),citta:field(p+'citta'),volume:field(out?'o_persone':origine==='landing'?'ordini_mensili':'spedizioni'),articoli:field(origine==='landing'?'numero_articoli':'sku'),dimensione_prodotti:field(origine==='landing'?'dimensione_prodotti':'dimensioni'),b2b:field('b2b'),piattaforme:field('piattaforme'),attivita_richieste:[field('o_attivita'),field('o_inizio')].filter(Boolean).join(' · '),inizio_previsto:field('o_inizio'),messaggio:field(p+'messaggio'),pagina_invio:str(meta.get('page_url'))};
 for(const key of ['utm_source','utm_medium','utm_campaign','utm_content','utm_term','gclid','fbclid','referrer','landing_page'])r[key]=field(p+key);
 r.telefono=phone(r.telefono_originale);r.canale=channel(r);
 if(!forms[formName.trim().toLowerCase()])error=error||'Modulo non riconosciuto: '+formName;
 if(!r.email&&!r.telefono)error=error||'Recapiti assenti nel modulo';
 r.stato=spam?'spam':error?'errore_import':'nuovo';r.errore_importazione=error||null;r.zapier_esito=spam?'non inoltrato: spam':'non configurato';
 r.payload={content_type:type,raw_body:raw,parsed,form_id:formId};return r;
}
