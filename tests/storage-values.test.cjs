const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const js=fs.readFileSync(path.join(__dirname,'../assets/storage-edit.js'),'utf8'),html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
function setup(){const row={id:'r',client_id:'c',observed_on:'2099-10-01',volume_m3:2,total_units:100,sku_count:2,zero_volume_skus:0,source_name:'file <test>.csv',date_source:'filename_epoch',created_at:'2099-10-01T00:00:00Z',items:[{sku:'one',qty:100,volume:0.02},{sku:'two',qty:0,volume:0.01}]},out={submit:{}},ctx={state:{admin:true,storageDays:[row]},esc:s=>String(s).replaceAll('<','&lt;').replaceAll('>','&gt;'),clientName:()=> 'Cliente test',date:String,num:String,showForm:(title,form,save)=>Object.assign(out,{title,form,save}),toast:t=>{out.toast=t},field:(n,l,v,t,a)=>`<label>${l}</label><input name="${n}" value="${v}" ${a||''}>`,$:()=>out.submit,api:async(route,args)=>Object.assign(out,{route,args})};vm.createContext(ctx);vm.runInContext(js,ctx);vm.runInContext(html.split('\n').find(l=>l.startsWith('function inventoryItemsTotal(')),ctx);return {ctx,row,out};}
test('Volumes keep eight decimals and accept Italian input; counts remain nonnegative safe integers',()=>{
 const {ctx}=setup();assert.equal(ctx.storageCorrectionVolume('4,12345678'),'4.12345678');assert.equal(ctx.storageCorrectionVolume('0'),'0');for(const n of ['',null,'-1','1e2','1.000000001','1.234,5','10000000000'])assert.throws(()=>ctx.storageCorrectionVolume(n));assert.equal(ctx.storageCorrectionInteger('0',2147483647),0);for(const n of ['', '-1','1.2','1e3','9007199254740992'])assert.throws(()=>ctx.storageCorrectionInteger(n,Number.MAX_SAFE_INTEGER));
});
test('Admin form edits selected totals only, sends a bounded snapshot and preserves raw source items',async()=>{
 const {ctx,row,out}=setup();const before=JSON.stringify(row);ctx.storageValuesForm(row.id);assert.match(out.form,/Volume totale \(m³\)/);assert.match(out.form,/Pezzi totali/);assert.match(out.form,/Numero di SKU/);assert.match(out.form,/file &lt;test&gt;/);
 await out.save({volume_m3:'4,12345678',total_units:'120',sku_count:'3',zero_volume_skus:'0'});assert.equal(out.route,'rpc/portal_edit_storage_values');assert.equal(out.args.body.p_volume,'4.12345678');assert.equal(out.args.body.p_units,120);assert.equal(out.args.body.p_skus,3);assert.equal(out.args.body.p_expected.observed_on,row.observed_on);assert(!('items' in out.args.body.p_expected));assert.equal(JSON.stringify(row),before);
 await assert.rejects(()=>out.save({volume_m3:'1',total_units:'120',sku_count:'1',zero_volume_skus:'2'}),/Altri controlli SKU/);
});
test('Very small stored volumes are shown without exponential notation, and non-admins cannot open the form',()=>{
 const {ctx,row,out}=setup();row.volume_m3=0.00000001;ctx.storageValuesForm(row.id);assert.match(out.form,/0,00000001/);delete out.form;ctx.state.admin=false;ctx.storageValuesForm(row.id);assert.equal(out.form,undefined);
});
test('Details clearly separate corrected totals from the preserved imported detail',()=>{
 const {ctx,row}=setup();assert.match(ctx.storageDetailTotalsNotice(row),/coincidono/);row.volume_m3=4;row.total_units=120;row.sku_count=3;assert.match(ctx.storageDetailTotalsNotice(row),/diversi dal dettaglio importato/);assert.match(ctx.storageDetailTotalsNotice(row),/100 pezzi · 2 SKU/);assert.equal(row.items[0].qty,100);
});
test('Daily row actions keep Detail and Edit date and add Edit values only inside the administrator branch',()=>{
 assert.match(html,/Modifica data<\/button> <button[^\n]*storageValuesForm/);assert.match(html,/state.admin\?[^\n]*storageEdit[^\n]*storageValuesForm/);assert.match(html,/storageDetailTotalsNotice\(r\)/);
});
