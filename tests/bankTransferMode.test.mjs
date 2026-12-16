import assert from 'node:assert/strict';
import {TEST_BANK,resolveBankTransferForOrder as resolve,isTestTransferReady} from '../lib/bankTransferMode.js';
const commercial={beneficiary:'Example',iban:'EXAMPLE',bic:'',delay_days:1,grace_days:0};
const base={isTest:true,commercial,testBank:TEST_BANK,validateCommercial:b=>b.iban==='EXAMPLE'};
const cases=[ [ {},true], [{testBank:null},false], [{testBank:{...TEST_BANK,bic:'X'}},false], [{testBank:commercial},false], [{isTest:false},true], [{isTest:false,commercial:{...commercial,iban:'bad'}},false], [{isTest:false,commercial:{...commercial,...TEST_BANK}},false], [{isTest:false,commercial:null},false], [{commercial:{delay_days:1}},true], [{commercial:{...commercial,delay_days:0}},false], [{commercial:{...commercial,grace_days:31}},false], [{isTest:false,validateCommercial:undefined},false], [{readError:true},false], [{isTest:undefined},false], [{testBank:{...TEST_BANK,extra:1}},false], [{commercial:{...commercial,grace_days:undefined}},true] ];
for(const [i,[patch,ok]] of cases.entries()){assert.equal(resolve({...base,...patch}).ok,ok);console.log('OK T'+(i+1));}
assert.deepEqual(resolve(base).bank,{...TEST_BANK,delay_days:1,grace_days:0});
assert.deepEqual(resolve({...base,isTest:false}).bank,commercial);
assert.equal(isTestTransferReady(TEST_BANK),true);
assert.equal(isTestTransferReady({...TEST_BANK,iban:commercial.iban}),false);
assert.equal(commercial.iban,'EXAMPLE');
console.log('TOUS LES TESTS OK (21 assertions)');
