import test from 'node:test'
import assert from 'node:assert/strict'
import {createDuelOperationQueue} from './cliDuelOperationQueue.js'
const flush=()=>new Promise(resolve=>setTimeout(resolve,0))
function setup(){const calls=[],accepted=[],discarded=[],failures=[];let counter=0;const queue=createDuelOperationQueue({createRequest:(entry,revision)=>({commandId:`id${++counter}`,sequence:revision+1,expectedRevision:revision,deviceId:entry.deviceId,operation:entry.operation}),send:payload=>new Promise((resolve,reject)=>calls.push({payload,resolve,reject})),onAccepted:v=>accepted.push(v),onDiscard:items=>discarded.push(...items),onError:v=>failures.push(v),onChange:()=>{}});queue.update({revision:0,allowed:true});return {queue,calls,accepted,discarded,failures}}
const command=(queue,text='enable')=>queue.enqueue({deviceId:'d1',operation:{type:'command',command:text}})
const ack=revision=>({revision,competition:{status:'active'},ownParticipant:{status:'in_progress'}})
test('rapid commands buffer without concurrent requests and use each acknowledged revision',async()=>{const {queue,calls}=setup();assert.equal(command(queue),true);assert.equal(command(queue,'conf t'),true);assert.equal(command(queue,'hostname Campus'),true);await flush();assert.equal(calls.length,1);calls[0].resolve(ack(1));await flush();assert.equal(calls.length,2);assert.equal(calls[1].payload.expectedRevision,1);assert.equal(calls[1].payload.sequence,2);calls[1].resolve(ack(2));await flush();calls[2].resolve(ack(3));await flush();assert.equal(queue.getState().entries.length,0);queue.dispose()})

test('a server-declared command rejection discards unsent commands before they can run in the wrong mode',async()=>{
 const {queue,calls,discarded}=setup();command(queue,'interface g0/1');command(queue,'no shutdown');await flush()
 calls[0].resolve({...ack(1),ownCommands:[{sequence:1,deviceId:'d1',accepted:false}]});await flush()
 assert.equal(calls.length,1);assert.equal(discarded.length,1);assert.equal(discarded[0].operation.command,'no shutdown');assert.equal(queue.getState().entries.length,0)
 command(queue,'show version');await flush();assert.equal(calls.length,2);queue.dispose()
})
test('uncertain transport freezes later commands and explicit retry uses identical ID/body',async()=>{const {queue,calls}=setup();command(queue);command(queue,'conf t');await flush();calls[0].reject(new Error('Network lost'));await flush();assert.equal(queue.getState().uncertain,true);assert.equal(command(queue,'end'),false);assert.equal(calls.length,1);queue.retry();await flush();assert.deepEqual(calls[1].payload,calls[0].payload);calls[1].resolve(ack(1));await flush();assert.equal(calls[2].payload.sequence,2);queue.dispose()})
test('pause discards unsent commands and does not replay them after resume',async()=>{const {queue,calls,discarded}=setup();command(queue);command(queue,'conf t');await flush();queue.update({revision:0,allowed:false});assert.equal(discarded.length,1);calls[0].resolve(ack(1));await flush();queue.update({revision:1,allowed:true});await flush();assert.equal(calls.length,1);queue.dispose()})
test('terminal acknowledgement stops queued commands before React can rerender',async()=>{const {queue,calls,discarded}=setup();command(queue);command(queue,'conf t');await flush();calls[0].resolve({revision:1,competition:{status:'completed'},ownParticipant:{status:'submitted'}});await flush();assert.equal(calls.length,1);assert.equal(discarded.length,1);queue.dispose()})
test('definitive rejection drops the rejected batch and never retries automatically',async()=>{const {queue,calls,discarded}=setup();command(queue);command(queue,'conf t');await flush();calls[0].reject(Object.assign(new Error('Paused'),{status:409}));await flush();assert.equal(queue.getState().uncertain,false);assert.equal(discarded.length,2);assert.equal(calls.length,1);queue.dispose()})
test('queue limit rejects overflow without changing submitted operations',()=>{const {queue}=setup();for(let i=0;i<20;i++)assert.equal(command(queue,`show clock ${i}`),true);assert.equal(command(queue,'overflow'),false);queue.dispose()})
test('dispose suppresses late acknowledgments and further commands',async()=>{const {queue,calls,accepted}=setup();command(queue);await flush();queue.dispose();calls[0].resolve(ack(1));await flush();assert.equal(accepted.length,0);assert.equal(command(queue),false)})
test('an invalid acknowledgment is uncertain and cannot advance the queue',async()=>{const {queue,calls}=setup();command(queue);command(queue,'conf t');await flush();calls[0].resolve({revision:0});await flush();assert.equal(queue.getState().uncertain,true);assert.equal(calls.length,1);queue.dispose()})

test('dispose before dispatch cannot send an operation after leaving the arena',async()=>{const {queue,calls}=setup();command(queue);queue.dispose();await flush();assert.equal(calls.length,0)})
test('a pause before dispatch preserves the operation without sending it',async()=>{const {queue,calls,discarded}=setup();command(queue);queue.update({revision:0,allowed:false});await flush();assert.equal(calls.length,0);assert.equal(discarded.length,1);queue.dispose()})

test('a newer authorized snapshot keeps the buffer moving with its canonical revision',async()=>{
 const calls=[];const queue=createDuelOperationQueue({createRequest:(entry,revision)=>({sequence:revision+1,expectedRevision:revision,...entry}),send:payload=>new Promise(resolve=>calls.push({payload,resolve})),onAccepted:()=>({revision:3,competition:{status:'active'},ownParticipant:{status:'in_progress'}}),onChange:()=>{},onError:()=>{},onDiscard:()=>assert.fail('An authorized newer snapshot must not discard the buffer')});queue.update({revision:0,allowed:true});command(queue);command(queue,'conf t');await flush();calls[0].resolve(ack(1));await flush();assert.equal(calls[1].payload.expectedRevision,3);assert.equal(calls[1].payload.sequence,4);queue.dispose()
})

test('temporary synchronization loss preserves the buffer and resumes only after readiness returns',async()=>{
 const {queue,calls,discarded}=setup();command(queue);command(queue,'conf t');await flush()
 queue.update({revision:0,allowed:true,ready:false});calls[0].resolve(ack(1));await flush()
 assert.equal(calls.length,1);assert.equal(discarded.length,0);assert.equal(queue.getState().entries.length,1)
 assert.equal(command(queue,'hostname Campus'),false)
 queue.update({revision:1,allowed:true,ready:true});await flush();assert.equal(calls.length,2);assert.equal(calls[1].payload.operation.command,'conf t');queue.dispose()
})

test('an exact saved command reconciles an uncertain request without resubmitting it',async()=>{
 const {queue,calls,discarded}=setup();command(queue);command(queue,'conf t');await flush();const payload=calls[0].payload
 calls[0].reject(new Error('Response lost after commit'));await flush()
 const snapshot={...ack(1),ownCommands:[{commandId:payload.commandId,sequence:payload.sequence,deviceId:'d1',command:'enable',accepted:true}]}
 queue.update({revision:1,allowed:true,ready:true,snapshot});await flush()
 assert.equal(queue.getState().uncertain,false);assert.equal(discarded.length,0);assert.equal(calls.length,2);assert.equal(calls[1].payload.operation.command,'conf t');assert.equal(calls[1].payload.sequence,2);queue.dispose()
})

test('a newer revision or a different command identity cannot acknowledge an uncertain request',async()=>{
 const {queue,calls}=setup();command(queue);await flush();calls[0].reject(new Error('Unknown transport'));await flush()
 for(const commandId of [undefined,'someone-else'])queue.update({revision:9,allowed:true,ready:true,snapshot:{...ack(9),ownCommands:[{commandId,sequence:1,deviceId:'d1',command:'enable',accepted:true}]}})
 await flush();assert.equal(queue.getState().uncertain,true);assert.equal(calls.length,1);queue.dispose()
})

test('snapshot confirmation invalidates a late transport and never lets it consume the next entry',async()=>{
 const {queue,calls}=setup();command(queue);command(queue,'conf t');await flush();const p=calls[0].payload
 queue.update({revision:1,allowed:true,ready:true,snapshot:{...ack(1),ownCommands:[{commandId:p.commandId,sequence:1,deviceId:'d1',command:'enable',accepted:true}]}});await flush()
 assert.equal(calls.length,2);assert.equal(queue.isCurrentRequest(p.commandId),false)
 calls[0].resolve(ack(1));await flush();assert.equal(queue.getState().entries.length,1);calls[1].resolve(ack(2));await flush();assert.equal(queue.getState().entries.length,0);queue.dispose()
})

test('a late failure after snapshot confirmation cannot freeze the next command',async()=>{
 const {queue,calls,failures}=setup();command(queue);command(queue,'conf t');await flush();const p=calls[0].payload
 queue.update({revision:1,allowed:true,snapshot:{...ack(1),ownCommands:[{commandId:p.commandId,sequence:1,deviceId:'d1',command:'enable',accepted:true}]}});await flush()
 calls[0].reject(Object.assign(new Error('Old transport failed'),{status:500}));await flush();assert.equal(queue.getState().uncertain,false);assert.equal(failures.length,0);assert.equal(queue.isCurrentRequest(calls[1].payload.commandId),true)
 calls[1].resolve(ack(2));await flush();assert.equal(queue.getState().entries.length,0);queue.dispose()
})

test('readiness lost before dispatch preserves an unsent operation without sending it',async()=>{
 const {queue,calls,discarded}=setup();command(queue);queue.update({revision:0,allowed:true,ready:false});await flush()
 assert.equal(calls.length,0);assert.equal(discarded.length,0);assert.equal(queue.getState().entries.length,1)
 queue.update({revision:0,allowed:true,ready:true});await flush();assert.equal(calls.length,1);assert.equal(calls[0].payload.operation.command,'enable');queue.dispose()
})

test('a late authorization denial still stops subsequent commands after snapshot reconciliation',async()=>{
 const {queue,calls,failures,accepted}=setup();command(queue);command(queue,'conf t');command(queue,'hostname Campus');await flush();const p=calls[0].payload
 queue.update({revision:1,allowed:true,snapshot:{...ack(1),ownCommands:[{commandId:p.commandId,sequence:1,deviceId:'d1',command:'enable',accepted:true}]}});await flush();assert.equal(calls.length,2)
 calls[0].reject(Object.assign(new Error('Access revoked'),{status:403}));await flush();assert.equal(failures.length,1);assert.equal(queue.getState().entries.length,0);assert.equal(queue.isCurrentRequest(calls[1].payload.commandId),false);assert.equal(command(queue,'end'),false)
 calls[1].resolve(ack(2));await flush();assert.equal(accepted.length,1);assert.equal(calls.length,2);queue.dispose()
})

test('readiness loss immediately before an uncertain retry preserves its original ID and body',async()=>{
 const {queue,calls}=setup();command(queue);await flush();const original=structuredClone(calls[0].payload)
 calls[0].reject(new Error('Response lost'));await flush();queue.retry();queue.update({revision:7,allowed:true,ready:false});await flush();assert.equal(calls.length,1)
 queue.update({revision:7,allowed:true,ready:true});await flush();assert.deepEqual(calls[1].payload,original);queue.dispose()
})
