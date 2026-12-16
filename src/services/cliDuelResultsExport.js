function localMidnight(value,next=false){
 if(!/^\d{4}-\d{2}-\d{2}$/.test(value))throw new Error('Enter a valid date.')
 const [y,m,d]=value.split('-').map(Number),date=new Date(y,m-1,d)
 if(date.getFullYear()!==y||date.getMonth()!==m-1||date.getDate()!==d)throw new Error('Enter a valid date.')
 if(next)date.setDate(date.getDate()+1)
 return date.toISOString()
}
export function duelResultFilters(value={}){
 const from=value.from?localMidnight(value.from):null,until=value.until?localMidnight(value.until,true):null
 if(from&&until&&from>=until)throw new Error('The end date must be on or after the start date.')
 return {p_title:(value.title||'').trim(),p_player:(value.player||'').trim(),p_class_id:value.classId||null,p_status:value.status||'',p_from:from,p_until:until}
}
function csvCell(value){
 let text=String(value??'')
 if(/^[\s\uFEFF]*[=+\-@]/.test(text)||/^[\t\r\n]/.test(text))text="'"+text
 return `"${text.replaceAll('"','""')}"`
}
export function resultDate(value){return value?new Date(value).toLocaleString():''}
export function resultSeconds(value){return value==null?'':(Number(value)/1000).toFixed(2)}
export function duelResultsCsv(rows){
 const headers=['Match ID','Match title','Match created (local time)','Match status','Player','Class / section','Opponent','Score','Maximum points','Percentage','Rank','Remaining HP','Maximum HP','Active time (seconds)','Player finished (local time)','Match ended (local time)','Winner','Outcome','Host']
 return '\uFEFF'+[headers,...rows.map(r=>[r.matchId,r.matchTitle,resultDate(r.createdAt),r.status,r.playerName,r.className,r.opponentName,r.scorePoints,r.maximumPoints,r.percentage,r.placement,r.hp,r.maximumHp,resultSeconds(r.elapsedMs),resultDate(r.finishedAt),resultDate(r.completedAt),r.winnerName,r.outcome,r.hostName])].map(row=>row.map(csvCell).join(',')).join('\r\n')
}
export async function collectDuelResults(load,filters,{pageSize=250,maxRows=10000}={}){
 const rows=[],seen=new Set();let total
 do{
  const page=await load({...filters,p_limit:pageSize,p_offset:rows.length})
  if(!Number.isInteger(page?.total)||!Array.isArray(page.rows))throw new Error('The result response is incomplete. Please retry.')
  if(page.total>maxRows)throw new Error('Export is limited to 10,000 player results. Narrow your filters and try again.')
  if(total!==undefined&&total!==page.total)throw new Error('Results changed during export. Please retry.')
  total=page.total
  if(rows.length<total&&!page.rows.length)throw new Error('The result response is incomplete. Please retry.')
  for(const row of page.rows){if(seen.has(row.participantId))throw new Error('Results changed during export. Please retry.');seen.add(row.participantId);rows.push(row)}
  if(rows.length>total)throw new Error('Results changed during export. Please retry.')
 }while(rows.length<total)
 return rows
}

export async function collectSelectedDuelResults(load,filters,selectedIds){
 const ids=[...new Set(selectedIds)]
 if(!ids.length)throw new Error('Select at least one player result to export.')
 if(ids.length>10000)throw new Error('Export is limited to 10,000 player results.')
 const found=new Map()
 for(let offset=0;offset<ids.length;offset+=250){
  const batch=ids.slice(offset,offset+250),page=await load({...filters,p_ids:batch})
  if(!Array.isArray(page?.rows)||page.rows.length!==batch.length||page.rows.some(row=>!batch.includes(row.participantId)||found.has(row.participantId)))throw new Error('Selected results changed or are unavailable. Refresh results and select them again.')
  for(const row of page.rows){if(found.has(row.participantId))throw new Error('Selected results changed or are unavailable.');found.set(row.participantId,row)}
 }
 if(found.size!==ids.length)throw new Error('Selected results changed or are unavailable.')
 return ids.map(id=>found.get(id))
}
