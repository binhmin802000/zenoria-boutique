import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const source=await readFile(new URL('../pages/api/checkout-transfer.js',import.meta.url),'utf8');
const mocks=`const SITE_SETTINGS_TABLE='site_settings', SHIPPING_KEY='shipping', DEFAULT_SHIPPING={}; const parseShippingSetting=()=>({}); const effectivePrice=p=>p.price; const computeTotals=()=>({subtotal:50,discount:0,shipping:5,total:55}); const supabase=globalThis.api; const supabaseAdmin=globalThis.admin; const validateTransferCheckout=x=>globalThis.validate(x);`;
let called=0, decision={ok:true,isTest:true}, rpcError=null, configError=null;
globalThis.api={from:()=>({select:()=>({in:()=>({eq:async()=>({data:[{id:1,name:'Test',price:50,is_unique:true}]}),then:resolve=>resolve({data:[]})})})})};
globalThis.admin={auth:{getUser:async()=>({data:{user:{id:'test',email:'test@example.invalid'}}})},from:()=>({select:()=>({in:async()=>({data:[{key:'production_mode',value:{enabled:false}}],error:configError})})}),rpc:async(name,args)=>{called++;assert.equal(name,'create_transfer_order');assert.equal(args.p_is_test,decision.isTest);assert.equal(args.p_total,55);return {data:{order_id:1,total:55,due_at:'example'},error:rpcError};}};
globalThis.validate=x=>{assert.equal(x.mode.enabled,false);return x.readError?{ok:false,code:'MODE_UNAVAILABLE'}:decision;};
const {default:handler}=await import('data:text/javascript;base64,'+Buffer.from(mocks+'\n'+source.replace(/^import .*$/gm,'')).toString('base64'));
async function run(auth=true){const res={status(n){this.code=n;return this},json(x){this.body=x;return this},setHeader(){}};await handler({method:'POST',headers:auth?{authorization:'Bearer token'}:{},body:{items:[{id:1,qty:1}],shipping:{}}},res);return res;}
for(const isTest of [true,false]){decision={ok:true,isTest};const r=await run();assert.equal(r.code,200);assert.deepEqual(Object.keys(r.body).sort(),['dueAt','ok','orderId','total']);}
for(const code of ['BANK_NOT_READY','MODE_UNAVAILABLE','ENVIRONMENT_BLOCKED','METHOD_DISABLED']){decision={ok:false,code};let before=called;assert.equal((await run()).code,['ENVIRONMENT_BLOCKED','METHOD_DISABLED'].includes(code)?403:503);assert.equal(called,before);}
assert.equal((await run(false)).code,401);decision={ok:true,isTest:true};configError={message:'failed'};assert.equal((await run()).code,503);configError=null;
for(const message of ['TRANSFER_CAP','PIECE_UNAVAILABLE:1']){rpcError={message};assert.equal((await run()).code,409);}
console.log('MP7 checkout route OK (10 scenarios, mocked dependencies)');
