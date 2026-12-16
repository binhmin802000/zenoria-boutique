import assert from "node:assert/strict";
import { decideProductionMode as decide } from "../lib/productionMode.js";
const base = {mode:{enabled:false},environment:"production",vercelEnv:"production",paymentMethods:{stripe_enabled:true,transfer_enabled:true},method:"transfer",stripeKey:"sk_test_example"};
const test = {allowed:true,isTest:true}, real = {allowed:true,isTest:false};
const on={mode:{enabled:true}}, card={method:"card"}, pilot={environment:"pilot",vercelEnv:undefined}, preview={environment:"preview",vercelEnv:"preview"};
const deny=code=>({allowed:false,code});
const cases=[
[{},test],[{stripeKey:undefined},test],[card,test],[{...card,stripeKey:"sk_live_example"},deny("STRIPE_MODE_MISMATCH")],
[{...pilot,stripeKey:undefined},test],[{...preview,...card},test],[on,real],[{...on,stripeKey:undefined},real],[{...on,...card,stripeKey:"sk_live_example"},real],
[{...on,...card},deny("STRIPE_MODE_MISMATCH")],[{...on,...card,stripeKey:undefined},deny("STRIPE_MODE_MISMATCH")],[{...on,...preview},deny("ENVIRONMENT_BLOCKED")],
[{...on,...pilot},deny("ENVIRONMENT_BLOCKED")],[{...on,environment:"development",vercelEnv:undefined},deny("ENVIRONMENT_BLOCKED")],[{...on,environment:undefined,vercelEnv:undefined},deny("ENVIRONMENT_BLOCKED")],
[{mode:null},deny("MODE_UNAVAILABLE")],[{mode:{enabled:"true"}},deny("MODE_UNAVAILABLE")],[{readError:true},deny("MODE_UNAVAILABLE")],
[{paymentMethods:{stripe_enabled:true,transfer_enabled:false}},deny("METHOD_DISABLED")],[{...pilot,...card,stripeKey:"sk_live_example"},deny("STRIPE_MODE_MISMATCH")],[{...on,...pilot,...card},deny("ENVIRONMENT_BLOCKED")],[{...on,vercelEnv:"preview"},deny("ENVIRONMENT_BLOCKED")],
[{mode:{enabled:false,extra:true}},deny("MODE_UNAVAILABLE")],[{paymentMethods:null},deny("PAYMENT_CONFIG_INVALID")],[{method:"other"},deny("METHOD_INVALID")],[{...card,stripeKey:"sk_test_"},deny("STRIPE_MODE_MISMATCH")],[{...on,vercelEnv:undefined},deny("ENVIRONMENT_BLOCKED")],[{...card,paymentMethods:{stripe_enabled:false,transfer_enabled:true}},deny("METHOD_DISABLED")]
];
for (const [i,[input,expected]] of cases.entries()) {assert.deepEqual(decide({...base,...input}),expected); console.log(`OK T${String(i+1).padStart(2,"0")}`);}
console.log(`TOUS LES TESTS OK (${cases.length})`);
