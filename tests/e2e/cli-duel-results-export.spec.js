import {test,expect} from '@playwright/test'
import {Buffer} from 'node:buffer'

const row=n=>({participantId:`p${n}`,matchId:`m${n}`,matchTitle:'Midterm Duel',createdAt:'2026-12-10T04:00:00Z',status:'completed',playerName:`Alice ${n}`,opponentName:'Bob',className:'Class A',scorePoints:10,maximumPoints:20,percentage:50,placement:1,hp:100,maximumHp:100,elapsedMs:1250,finishedAt:'2026-12-10T04:01:00Z',winnerName:`Alice ${n}`,outcome:'Victory'})
async function fixture(page,{total=251,failExport=false,failSelected=false,host=true}={}){
 const calls=[]
 await page.route('**/rest/v1/**',route=>{
  const name=new URL(route.request().url()).pathname.split('/').at(-1),args=route.request().postDataJSON()
  if(name==='get_cli_duel_workspace')return route.fulfill({json:{canHost:host,matches:[],candidates:[],compatibleLabs:[]}})
  if(name==='get_cli_duel_selected_results'){calls.push(args);return failSelected?route.fulfill({status:403,json:{message:'Selected results are unavailable.'}}):route.fulfill({json:{rows:args.p_ids.map(id=>row(Number(id.slice(1))))}})}
  if(name!=='get_cli_duel_results')return route.fulfill({json:[]})
  calls.push(args)
  if(failExport&&args.p_limit===250&&args.p_offset>0)return route.fulfill({status:403,json:{message:'Host access is required.'}})
  const size=Math.max(0,Math.min(args.p_limit,total-args.p_offset))
  return route.fulfill({json:{total,classes:[{id:'c1',name:'Class A'}],rows:Array.from({length:size},(_,n)=>row(n+args.p_offset))}})
 })
 await page.goto('/?uat-role=instructor#/instructor/competitions')
 if(host){await page.getByRole('button',{name:'Results & export',exact:true}).click();await expect(page.getByText(`${total} matching player result${total===1?'':'s'}`,{exact:true})).toBeVisible()}
 return calls
}
test('host filters and exports all pages, preserving applied filters while drafts change',async({page})=>{
 const calls=await fixture(page)
 await page.getByLabel('Match title',{exact:true}).fill('Midterm')
 await page.getByLabel('Player name',{exact:true}).fill('Alice')
 await page.getByLabel('Class / section',{exact:true}).selectOption('c1')
 await page.getByLabel('Match status',{exact:true}).selectOption('completed')
 await page.getByLabel('Created from',{exact:true}).fill('2026-12-10')
 await page.getByLabel('Created through',{exact:true}).fill('2026-12-10')
 await page.getByRole('button',{name:'Apply filters',exact:true}).click()
 await expect(page.getByRole('button',{name:'Export all filtered',exact:true})).toBeEnabled()
 expect(calls.at(-1)).toMatchObject({p_title:'Midterm',p_player:'Alice',p_class_id:'c1',p_status:'completed',p_offset:0})
 expect(Date.parse(calls.at(-1).p_until)).toBeGreaterThan(Date.parse(calls.at(-1).p_from))
 await page.getByLabel('Match title',{exact:true}).fill('Unapplied draft')
 const pending=page.waitForEvent('download');await page.getByRole('button',{name:'Export all filtered',exact:true}).click();const download=await pending
 expect(download.suggestedFilename()).toMatch(/^ccna-cli-duel-results-.*\.csv$/)
 const stream=await download.createReadStream();const chunks=[];for await(const chunk of stream)chunks.push(chunk)
 const csv=Buffer.concat(chunks).toString('utf8')
 expect(csv.split('\r\n')).toHaveLength(252);expect(csv).toContain('Alice 250');expect(csv).toContain('Active time (seconds)')
 expect(calls.filter(c=>c.p_limit===250).map(c=>[c.p_title,c.p_offset])).toEqual([['Midterm',0],['Midterm',250]])
 await expect(page.getByText('Exported 251 player results.',{exact:true})).toBeVisible()
 await page.getByRole('button',{name:'Next results',exact:true}).click();await expect(page.getByText('51–100 of 251',{exact:true})).toBeVisible()
 await page.getByRole('button',{name:'Reset filters',exact:true}).click();await expect(page.getByLabel('Match title',{exact:true})).toHaveValue('');await expect(page.getByRole('button',{name:'Previous results',exact:true})).toBeDisabled()
})
test('export failure does not download partial results and remains retryable',async({page})=>{
 await fixture(page,{failExport:true});let downloads=0;page.on('download',()=>downloads++)
 await page.getByRole('button',{name:'Export all filtered',exact:true}).click();await expect(page.getByRole('alert')).toContainText('Host access is required.')
 expect(downloads).toBe(0);await expect(page.getByRole('button',{name:'Export all filtered',exact:true})).toBeEnabled()
})
test('mobile results filters fit the screen, empty exports are disabled, invalid dates show feedback',async({page})=>{
 await page.setViewportSize({width:390,height:844});await fixture(page,{total:0})
 await expect(page.getByText('No player results match these filters.')).toBeVisible();await expect(page.getByRole('button',{name:'Export all filtered',exact:true})).toBeDisabled()
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true)
 await page.getByLabel('Created from',{exact:true}).fill('2026-12-11');await page.getByLabel('Created through',{exact:true}).fill('2026-12-10');await page.getByRole('button',{name:'Apply filters',exact:true}).click();await expect(page.getByRole('alert')).toContainText('end date')
})
test('student workspace does not offer result export',async({page})=>{
 await fixture(page,{host:false});await expect(page.getByRole('button',{name:'Results & export',exact:true})).toHaveCount(0)
})

test('checkboxes select individual results across pages and filters clear the selection',async({page})=>{
 const calls=await fixture(page,{total:60})
 await page.getByRole('checkbox',{name:'Select this page',exact:true}).check();await expect(page.getByText('50 selected',{exact:true})).toBeVisible()
 await page.getByRole('button',{name:'Clear selection',exact:true}).click();await expect(page.getByRole('button',{name:'Export selected',exact:true})).toBeDisabled()
 await page.getByRole('checkbox',{name:'Select result for Alice 0 in Midterm Duel',exact:true}).check()
 await page.getByRole('button',{name:'Next results',exact:true}).click();await expect(page.getByText('51–60 of 60',{exact:true})).toBeVisible()
 await page.getByRole('checkbox',{name:'Select result for Alice 50 in Midterm Duel',exact:true}).check();await expect(page.getByText('2 selected',{exact:true})).toBeVisible()
 const pending=page.waitForEvent('download');await page.getByRole('button',{name:'Export selected',exact:true}).click();const download=await pending
 const chunks=[];for await(const chunk of await download.createReadStream())chunks.push(chunk)
 const csv=Buffer.concat(chunks).toString('utf8');expect(csv.split('\r\n')).toHaveLength(3);expect(csv).toContain('Alice 0');expect(csv).toContain('Alice 50')
 expect(calls.find(args=>args.p_ids)?.p_ids).toEqual(['p0','p50'])
 await page.getByRole('button',{name:'Previous results',exact:true}).click();await expect(page.getByRole('checkbox',{name:'Select result for Alice 0 in Midterm Duel',exact:true})).toBeChecked()
 await page.getByRole('button',{name:'Apply filters',exact:true}).click();await expect(page.getByText('0 selected',{exact:true})).toBeVisible()
})
test('unavailable selected results never produce a partial CSV',async({page})=>{
 await fixture(page,{total:2,failSelected:true});let downloads=0;page.on('download',()=>downloads++)
 await page.getByRole('checkbox',{name:'Select result for Alice 0 in Midterm Duel',exact:true}).check();await page.getByRole('button',{name:'Export selected',exact:true}).click()
 await expect(page.getByRole('alert')).toContainText('Selected results are unavailable.');expect(downloads).toBe(0)
})
