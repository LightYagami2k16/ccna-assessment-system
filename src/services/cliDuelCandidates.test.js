import test from 'node:test'
import assert from 'node:assert/strict'
import {searchDuelCandidates} from './cliDuelCandidates.js'
const candidates=[{studentId:'ana',displayName:'Ana Reyes',email:'other@example.test',classId:'a',className:'Class A'},{studentId:'ana',displayName:'Ana Reyes',classId:'b',className:'Class B'},{studentId:'ben',displayName:'Ben Cruz',classId:'a',className:'Class A'}]
test('autocomplete shows matching names only and retains class enrollments',()=>{
 assert.equal(searchDuelCandidates(candidates,' ANA ').length,2)
 assert.equal(searchDuelCandidates(candidates,'ben')[0].studentId,'ben')
 assert.deepEqual(searchDuelCandidates(candidates,'Class A'),[])
 assert.deepEqual(searchDuelCandidates(candidates,'other@example.test'),[])
 assert.deepEqual(searchDuelCandidates(candidates,'missing'),[])
})
test('blank input never opens a full student list',()=>{
 assert.deepEqual(searchDuelCandidates(candidates,''),[])
 assert.deepEqual(searchDuelCandidates(candidates,'   '),[])
 assert.equal(candidates.length,3)
})
