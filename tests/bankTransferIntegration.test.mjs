import assert from "node:assert/strict";
import {validateTransferCheckout as check} from "../lib/bankTransferValidation.js";
import {TEST_BANK} from "../lib/bankTransferMode.js";
// Publicly known IBAN-format example, never used to initiate a payment.
const commercial={beneficiary:"EXAMPLE",iban:"GB82WEST12345698765432",bic:"",delay_days:1,grace_days:0};
const base={mode:{enabled:false},environment:"production",vercelEnv:"production",paymentMethods:{stripe_enabled:false,transfer_enabled:true},commercial,testBank:TEST_BANK};
const on={mode:{enabled:true}};
const cases=[ [on,true],[{...on,commercial:{...commercial,iban:"GB83WEST12345698765432"}},false],[{},true],[{...on,commercial:{...commercial,...TEST_BANK}},false],[{commercial:{delay_days:1,grace_days:0}},true],[{mode:null},false],[{readError:true},false],[{paymentMethods:{stripe_enabled:false,transfer_enabled:false}},false],[{commercial:{...commercial,delay_days:0}},false],[{commercial:{...commercial,grace_days:31}},false],[{...on,commercial:{...commercial,bic:""}},true],[{testBank:null},false],[{...on,testBank:null},true],[{...on,vercelEnv:"preview"},false],[{...on,environment:"pilot"},false],[{commercial:null},false],[{...on,commercial:{...commercial,bic:"bad"}},false],[{commercial:{...commercial,delay_days:"1"}},false] ];
for(const [i,[patch,ok]] of cases.entries()){assert.equal(check({...base,...patch}).ok,ok);console.log(`OK T${i+1}`);}
assert.deepEqual(check(base),{ok:true,isTest:true,delay_days:1,grace_days:0});
assert.deepEqual(check({...base,...on}),{ok:true,isTest:false,delay_days:1,grace_days:0});
console.log('MP7-2c-1 OK (20 assertions)');
