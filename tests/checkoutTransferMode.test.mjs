import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {validateTransferCart,buildTransferLines} from '../lib/transferCartValidation.js';
import * as financial from '../lib/transferFinancialValidation.js';
import * as cart from '../lib/transferCartValidation.js';
const asModule = code => 'data:text/javascript;base64,' + Buffer.from(code).toString('base64');
const shippingSource = await readFile(new URL('../lib/shippingSettings.js',import.meta.url),'utf8');
const totalsSource = await readFile(new URL('../lib/cartTotals.js',import.meta.url),'utf8');
const totals = await import(asModule(totalsSource.replace(/(["'])\.\/shippingSettings(?:\.js)?\1/, JSON.stringify(asModule(shippingSource)))));
globalThis.mp3Deps = {...financial,...cart,...totals};
const source=await readFile(new URL('../pages/api/checkout-transfer.js',import.meta.url),'utf8');
const idem = await import('../lib/transferIdempotency.js');
const {createHash}=await import('node:crypto');
globalThis.mp3Idem={...idem,createHash};
const mocks=`const {validTransferKey,transferIntent,createHash}=globalThis.mp3Idem; const SITE_SETTINGS_TABLE='site_settings', SHIPPING_KEY='shipping'; const supabase=globalThis.api; const supabaseAdmin=globalThis.admin; const validateTransferCheckout=x=>globalThis.validate(x); const {validateTransferCart,buildTransferLines,validPrices,validShipping,validPromo,validTotals,computeTotals,effectivePrice}=globalThis.mp3Deps;`;
globalThis.cart={validateTransferCart,buildTransferLines};
let lookupState={state:'missing'}, lookupError=null, lastLookup;
const testKey='12345678-1234-4234-8234-123456789abc';
let called=0, decision={ok:true,isTest:true}, rpcError=null, configError=null;
const normalShipping={enabled:true,threshold:75,fee:5};
const normalProduct={id:1,name:'Test',price:50,is_unique:true,active:true};
let products=[normalProduct], shipping=normalShipping, promo=null, promoError=null, shippingError=null;
let expectedTotal=55, lastArgs;
globalThis.api={from:table=>({select:()=>{
  if(table==='products') return {in:()=>({eq:async()=>({data:products})})};
  if(table==='site_settings') return {in:async()=>({data:shipping?[{key:'shipping',value:shipping}]:[],error:shippingError})};
  assert.equal(table,'promo_codes');
  const query={eq:()=>query,maybeSingle:async()=>({data:promo,error:promoError})};
  return query;
}})};
globalThis.admin={auth:{getUser:async()=>({data:{user:{id:'test',email:'test@example.invalid'}}})},from:()=>({select:()=>({in:async()=>({data:[{key:'production_mode',value:{enabled:false}}],error:configError})})}),rpc:async(name,args)=>{if(name==='mp3_transfer_attempt'){lastLookup=args;return {data:lookupState,error:lookupError};}called++;assert.equal(name,'mp3_create_transfer_once');assert.equal(args.p_key,testKey);assert.match(args.p_fingerprint,/^[0-9a-f]{64}$/);assert.equal(args.p_is_test,decision.isTest);assert.equal(args.p_total,expectedTotal);lastArgs=args;assert.equal(args.p_items[0].qty,1);return {data:{order_id:1,total:expectedTotal,due_at:'example'},error:rpcError};}};
globalThis.validate=x=>{assert.equal(x.mode.enabled,false);return x.readError?{ok:false,code:'MODE_UNAVAILABLE'}:decision;};
const {default:handler}=await import('data:text/javascript;base64,'+Buffer.from(mocks+'\n'+source.replace(/^import .*$/gm,'')).toString('base64'));
async function run(auth=true,items=[{id:1,qty:1}],promoCode=null,override={}){const res={status(n){this.code=n;return this},json(x){this.body=x;return this},setHeader(){}};await handler({method:'POST',headers:auth?{authorization:'Bearer token'}:{},body:{items,promoCode,shipping:{},idempotencyKey:testKey,...override}},res);return res;}
for(const isTest of [true,false]){decision={ok:true,isTest};const r=await run();assert.equal(r.code,200);assert.deepEqual(Object.keys(r.body).sort(),['dueAt','ok','orderId','total']);}
for(const code of ['BANK_NOT_READY','MODE_UNAVAILABLE','ENVIRONMENT_BLOCKED','METHOD_DISABLED']){decision={ok:false,code};let before=called;assert.equal((await run()).code,['ENVIRONMENT_BLOCKED','METHOD_DISABLED'].includes(code)?403:503);assert.equal(called,before);}
assert.equal((await run(false)).code,401);decision={ok:true,isTest:true};configError={message:'failed'};assert.equal((await run()).code,503);configError=null;
for(const [message,status] of [['TRANSFER_CAP',409],['PIECE_UNAVAILABLE:1',409],['STOCK_UNAVAILABLE:1',409],['PRODUCTION_MODE_CHANGED',409],['PRODUCTION_MODE_INVALID',503],['PAYMENT_CONFIG_INVALID',503]]){rpcError={message};assert.equal((await run()).code,status);}
rpcError=null;
for(const [items,status] of [[[{id:1,qty:0}],400],[[{id:1,qty:2}],409],[[{id:1,qty:1},{id:2,qty:1}],409],[[{id:1,qty:1},{id:1,qty:1}],400]]){let before=called;assert.equal((await run(true,items)).code,status);assert.equal(called,before);}
console.log('MP3-4b route OK (18 scenarios, mocked dependencies)');

const activePromo={type:'percent',value:20,active:true};
let extra=0;
async function reject(status, code=null) {
  const before=called;
  assert.equal((await run(true,[{id:1,qty:1}],code)).code,status);
  assert.equal(called,before,'RPC must not be called for invalid financial data');
  extra++;
}
async function accept({sub,disc,ship,total},code=null) {
  expectedTotal=total;
  assert.equal((await run(true,[{id:1,qty:1}],code)).code,200);
  assert.deepEqual([lastArgs.p_subtotal,lastArgs.p_discount,lastArgs.p_shipping,lastArgs.p_total],[sub,disc,ship,total]);
  extra++;
}
for(const p of [null,{...activePromo,active:false},{...activePromo,ends_at:'2000-01-01T00:00:00Z'},{...activePromo,starts_at:'2999-01-01T00:00:00Z'},{...activePromo,value:150},{...activePromo,type:'fixed',value:-1}]) {promo=p;await reject(409,'PROMO');}
promoError={message:'offline'};await reject(503,'PROMO');promoError=null;
shippingError={message:'offline'};await reject(503);shippingError=null;
for(const cfg of [null,{enabled:true,threshold:75},{enabled:true,threshold:75,fee:0.49}]) {shipping=cfg;await reject(503);}
shipping=normalShipping;
for(const patch of [{price:-1},{price:'50'},{price:50.001},{promo_price:-1}]) {products=[{...normalProduct,...patch}];await reject(503);}
products=[{...normalProduct,price:100,promo_price:80}];promo=activePromo;
await accept({sub:80,disc:16,ship:0,total:64},' promo ');assert.equal(lastArgs.p_promo_code,'PROMO');assert.equal(lastArgs.p_items[0].unit_price,'80.00');
promo={...activePromo,value:100};await accept({sub:80,disc:80,ship:5,total:5},'PROMO');
promo={...activePromo,type:'fixed',value:150};await accept({sub:80,disc:80,ship:5,total:5},'PROMO');
promo={...activePromo,type:'shipping'};await accept({sub:80,disc:0,ship:0,total:80},'PROMO');
for(const [message,status] of [['FINANCIAL_CHANGED',409],['FINANCIAL_INVALID',503],['PROMO_INVALID',409]]) {rpcError={message};assert.equal((await run()).code,status);extra++;}
console.log(`MP3-4c finance route OK (${extra} scenarios; shared computeTotals, mocked Supabase and mode decision)`);


const idemBefore=called;
assert.equal((await run(true,undefined,null,{idempotencyKey:null})).code,400);
assert.equal((await run(true,undefined,null,{idempotencyKey:'invalid'})).code,400);
lookupError={message:'offline'};assert.equal((await run()).code,503);lookupError=null;
lookupState={state:'retired'};assert.equal((await run()).body.code,'IDEMPOTENCY_RETIRED');
assert.deepEqual((await run(true,undefined,null,{action:'recover'})).body,{ok:true,retired:true});
assert.equal(lastLookup.p_retire,true);
const savedFingerprint=createHash('sha256').update(testKey+'\n'+idem.transferIntent([{id:1,qty:1}],null,{})).digest('hex');
lookupState={state:'found',fingerprint:savedFingerprint,order_id:12,total:55,due_at:'original',status:'cancelled',is_test:true};
products=[]; decision={ok:false,code:'METHOD_DISABLED'};
const replayed=await run();assert.equal(replayed.code,200);assert.deepEqual(replayed.body,{ok:true,orderId:12,total:55,dueAt:'original',status:'cancelled',isTest:true,replayed:true});
assert.equal((await run(true,[{id:1,qty:2}])).body.code,'IDEMPOTENCY_CONFLICT');
assert.equal((await run(true,undefined,null,{shipping:{line1:'changed'}})).body.code,'IDEMPOTENCY_CONFLICT');
assert.equal((await run(true,undefined,null,{action:'recover'})).body.orderId,12);
assert.equal(lastLookup.p_user_id,'test');assert.equal(called,idemBefore);
console.log('MP3-4d route OK: replay, conflict, retirement and fail-closed lookup');
