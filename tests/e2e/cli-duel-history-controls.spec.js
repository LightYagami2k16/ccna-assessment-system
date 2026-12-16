import {test,expect} from '@playwright/test'

const live={competition:{id:'live',title:'Live classroom match',hostControlled:true,canHost:true,status:'active',durationMinutes:30},participants:[{displayName:'Alice'},{displayName:'Bob'}]}
const ended={competition:{id:'ended',title:'Old classroom match',hostControlled:true,canHost:true,status:'completed',durationMinutes:30},participants:[{displayName:'Alice'},{displayName:'Bob'}]}
async function setup(page,{admin=false,legacy=false,failConfirm=false}={}){
 const actions=[];let cleared=false,cancelled=false
 await page.route('**/rest/v1/**',route=>{
  const endpoint=new URL(route.request().url()).pathname.split('/').at(-1),args=route.request().postDataJSON()
  if(endpoint==='get_cli_duel_workspace')return route.fulfill({json:{canHost:true,candidates:[],compatibleLabs:[],matches:[cancelled?{...live,competition:{...live.competition,status:'cancelled'}}:legacy?{...live,competition:{...live.competition,hostControlled:false}}:live,...(cleared?[]:[ended])]}})
  if(endpoint==='get_cli_duel')return route.fulfill({json:{...live,competition:{...live.competition,hostControlled:false,status:cancelled?'cancelled':'active'},participants:live.participants.map((p,index)=>({...p,id:`p${index}`,status:'in_progress',scorePoints:0,maximumPoints:10,hp:100}))}})
  if(endpoint==='prepare_cli_duel_history_action'){actions.push({endpoint,...args});return route.fulfill({json:{token:args.p_scope==='all'?'all-token':'own-token',code:args.p_scope==='all'?'9081':'0427',action:args.p_action,scope:args.p_scope,matchTitle:live.competition.title,matchCount:args.p_action==='cancel'?1:3,playerCount:args.p_action==='cancel'?2:6,protectedCount:1,canClearAll:admin}})}
  if(endpoint==='confirm_cli_duel_history_action'){actions.push({endpoint,...args});if(failConfirm)return route.fulfill({status:409,json:{message:'History changed. Reopen confirmation.'}});if(args.p_reason!==undefined)cancelled=true;else cleared=true;return route.fulfill({json:cancelled?{cancelledMatches:1}:{deletedMatches:3,deletedPlayers:6}})}
  return route.fulfill({json:[]})
 })
 await page.goto('/?uat-role=instructor#/instructor/competitions');await expect(page.getByRole('heading',{name:'CLI Duels',exact:true})).toBeVisible()
 return actions
}
test('live-card cancellation requires the displayed four-digit code and retains cancelled history',async({page})=>{
 const actions=await setup(page),card=page.locator('.duel-match').filter({hasText:'Live classroom match'})
 await expect(card.getByRole('button',{name:'Enter host arena',exact:true})).toBeVisible();await expect(card.getByRole('button',{name:'Cancel match',exact:true})).toBeVisible();await card.getByRole('button',{name:'Cancel match',exact:true}).click()
 const popup=page.getByRole('dialog');await expect(popup).toBeVisible();await expect(popup.getByTestId('duel-confirmation-code')).toHaveText('0427')
 const confirm=popup.getByRole('button',{name:'Confirm cancellation',exact:true});await expect(confirm).toBeDisabled();await popup.getByLabel('Confirmation code',{exact:true}).fill('1111');await expect(confirm).toBeDisabled()
 await popup.getByLabel('Confirmation code',{exact:true}).fill('0427');await confirm.click();await expect(popup).toHaveCount(0)
 await expect(card).toContainText('cancelled');await expect(card.getByRole('button',{name:'Cancel match',exact:true})).toHaveCount(0)
 expect(actions.filter(a=>a.endpoint==='confirm_cli_duel_history_action')).toHaveLength(1)
})
test('clear history defaults to own, previews shared deletion, and preserves the live card',async({page})=>{
 const actions=await setup(page)
 await page.getByRole('button',{name:'Clear history',exact:true}).click();const popup=page.getByRole('dialog')
 await expect(popup).toContainText('3 matches');await expect(popup).toContainText('6 player records');await expect(popup).toContainText('students');await expect(popup.getByLabel('History scope',{exact:true})).toHaveCount(0)
 await popup.getByLabel('Confirmation code',{exact:true}).fill('0427');await popup.getByRole('button',{name:'Permanently clear history',exact:true}).click()
 await expect(page.locator('.duel-match').filter({hasText:'Old classroom match'})).toHaveCount(0)
 await expect(page.locator('.duel-match').filter({hasText:'Live classroom match'})).toBeVisible();expect(actions[0].p_scope).toBe('own')
})
test('admin all-host scope regenerates confirmation and dismissing performs no deletion',async({page})=>{
 const actions=await setup(page,{admin:true});await page.getByRole('button',{name:'Clear history',exact:true}).click();const popup=page.getByRole('dialog')
 await expect(popup.getByLabel('History scope',{exact:true})).toHaveValue('own');await popup.getByLabel('Confirmation code',{exact:true}).fill('0427')
 await popup.getByLabel('History scope',{exact:true}).selectOption('all');await expect(popup.getByTestId('duel-confirmation-code')).toHaveText('9081');await expect(popup.getByLabel('Confirmation code',{exact:true})).toHaveValue('')
 await expect(popup).toContainText('every host');await popup.getByRole('button',{name:'Keep history',exact:true}).click()
 expect(actions.filter(a=>a.endpoint==='confirm_cli_duel_history_action')).toHaveLength(0)
})

test('existing match-detail cancellation uses the same confirmation dialog',async({page})=>{
 await setup(page,{legacy:true});await page.locator('.duel-match').filter({hasText:'Live classroom match'}).getByRole('button',{name:'Show details',exact:true}).click()
 await page.getByRole('button',{name:'Cancel match',exact:true}).click();const popup=page.getByRole('dialog');await expect(popup.getByTestId('duel-confirmation-code')).toHaveText('0427')
 await popup.getByLabel('Confirmation code',{exact:true}).fill('0427');await popup.getByRole('button',{name:'Confirm cancellation',exact:true}).click();await expect(popup).toHaveCount(0)
 await expect(page.getByText('Cancelled by host.',{exact:true})).toHaveCount(0)
})
test('failed confirmation stays open and mobile dialog fits the viewport',async({page})=>{
 await page.setViewportSize({width:390,height:844});await setup(page,{failConfirm:true});await page.getByRole('button',{name:'Clear history',exact:true}).click()
 const popup=page.getByRole('dialog');await expect(popup.getByTestId('duel-confirmation-code')).toBeVisible();const box=await popup.boundingBox();expect(box.width).toBeLessThanOrEqual(390)
 await popup.getByLabel('Confirmation code',{exact:true}).fill('0427');await popup.getByRole('button',{name:'Permanently clear history',exact:true}).click()
 await expect(popup.getByRole('alert')).toContainText('History changed.');await expect(page.locator('.duel-match').filter({hasText:'Old classroom match'})).toBeVisible()
 await popup.getByRole('button',{name:'Get new code',exact:true}).click();await expect(popup.getByLabel('Confirmation code',{exact:true})).toHaveValue('')
})
