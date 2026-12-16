import test from 'node:test'
import assert from 'node:assert/strict'
import {duelResultFilters,duelResultsCsv,collectDuelResults,collectSelectedDuelResults} from './cliDuelResultsExport.js'

test('date filters include the whole selected local day and reject reversed/invalid dates',()=>{
 const filters=duelResultFilters({title:'  Midterm  ',player:' Ana ',classId:'c1',status:'completed',from:'2026-12-10',until:'2026-12-10'})
 assert.equal(filters.p_title,'Midterm');assert.equal(filters.p_player,'Ana');assert.equal(filters.p_class_id,'c1')
 assert.equal(new Date(filters.p_from).getHours(),0)
 assert.equal(new Date(filters.p_until).getDate(),11)
 assert.throws(()=>duelResultFilters({from:'2026-12-11',until:'2026-12-10'}),/date/i)
 assert.throws(()=>duelResultFilters({from:'2026-02-30'}),/date/i)
})
test('CSV quotes names, preserves zero values, distinguishes missing times and protects formulas',()=>{
 const csv=duelResultsCsv([{matchTitle:'=SUM(1,2)',playerName:'A, "B"',opponentName:'\t=unsafe',scorePoints:0,maximumPoints:20,percentage:0,hp:0,maximumHp:100,elapsedMs:0,placement:2,status:'cancelled'}])
 assert.ok(csv.startsWith('\uFEFF'))
 assert.ok(csv.includes('"\'=SUM(1,2)"'))
 assert.ok(csv.includes('"A, ""B"""'))
 assert.ok(csv.includes("'\t=unsafe"))
 assert.ok(csv.includes('"0.00"'))
 assert.ok(!csv.includes('Invalid Date'));assert.ok(!csv.includes('undefined'))
})
test('export fetches every page with the same filters and fails rather than truncates',async()=>{
 const calls=[];const filters={p_title:'Midterm'}
 const rows=await collectDuelResults(async(args)=>{calls.push(args);return {total:3,rows:args.p_offset===0?[{participantId:'1'},{participantId:'2'}]:[{participantId:'3'}]}},filters,{pageSize:2})
 assert.equal(rows.length,3);assert.deepEqual(calls.map(c=>c.p_offset),[0,2]);assert.ok(calls.every(c=>c.p_title==='Midterm'))
 await assert.rejects(()=>collectDuelResults(async()=>({total:10001,rows:[]}),{}),/10,000|10000/)
 await assert.rejects(()=>collectDuelResults(async()=>({total:2,rows:[]}),{}),/changed|incomplete/i)
 await assert.rejects(()=>collectDuelResults(async()=>{throw Error('Access denied')},{}),/Access denied/)
})

test('selected export revalidates exact unique IDs under applied filters and rejects missing rows',async()=>{
 const calls=[]
 const result=await collectSelectedDuelResults(async args=>{calls.push(args);return {rows:args.p_ids.map(participantId=>({participantId}))}},{p_title:'Final'},['one','two','one'])
 assert.equal(result.length,2);assert.deepEqual(calls[0],{p_title:'Final',p_ids:['one','two']})
 await assert.rejects(()=>collectSelectedDuelResults(async()=>({rows:[]}),{},['gone']),/changed|unavailable/i)
 await assert.rejects(()=>collectSelectedDuelResults(async()=>({rows:[{participantId:'wrong'}]}),{},['one']),/changed|unavailable/i)
 await assert.rejects(()=>collectSelectedDuelResults(async()=>({rows:[]}),{},[]),/select/i)
})
