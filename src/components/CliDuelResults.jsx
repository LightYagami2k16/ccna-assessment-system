import {useEffect,useRef,useState} from 'react'
import {getDuelResults,duelError} from '../services/cliDuelService'
import {collectDuelResults,duelResultFilters,duelResultsCsv,resultDate,resultSeconds} from '../services/cliDuelResultsExport'

const EMPTY={title:'',classId:'',player:'',from:'',until:'',status:''},PAGE_SIZE=50
export default function CliDuelResults({onBack}){
 const [draft,setDraft]=useState(EMPTY),[applied,setApplied]=useState(()=>duelResultFilters()),[offset,setOffset]=useState(0)
 const [data,setData]=useState(null),[classes,setClasses]=useState([]),[loading,setLoading]=useState(true),[exporting,setExporting]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState(''),[retry,setRetry]=useState(0)
 const request=useRef(0),alive=useRef(true)
 useEffect(()=>{alive.current=true;return()=>{alive.current=false}},[])
 useEffect(()=>{
  const generation=++request.current;let cancelled=false
  getDuelResults({...applied,p_limit:PAGE_SIZE,p_offset:offset}).then(result=>{if(!cancelled&&generation===request.current){setData(result);setClasses(result.classes||[]);setLoading(false)}}).catch(failure=>{if(!cancelled&&generation===request.current){setError(duelError(failure));setLoading(false)}})
  return()=>{cancelled=true}
 },[applied,offset,retry])
 function field(name,value){setDraft(current=>({...current,[name]:value}))}
 function apply(event){event.preventDefault();try{const filters=duelResultFilters(draft);setError('');setNotice('');setData(null);setLoading(true);setOffset(0);setApplied(filters)}catch(failure){setError(failure.message)}}
 function reset(){setDraft(EMPTY);setError('');setNotice('');setLoading(true);setData(null);setOffset(0);setApplied(duelResultFilters())}
 function page(next){setLoading(true);setError('');setData(null);setOffset(next)}
 async function download(){
  setExporting(true);setError('');setNotice('')
  try{
   const rows=await collectDuelResults(getDuelResults,applied)
   if(!alive.current)return
   if(!rows.length){setNotice('No matching player results to export.');return}
   const url=URL.createObjectURL(new Blob([duelResultsCsv(rows)],{type:'text/csv;charset=utf-8'})),link=document.createElement('a')
   link.href=url;link.download=`ccna-cli-duel-results-${new Date().toISOString().replaceAll(':','-').slice(0,19)}.csv`;document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),1000)
   setNotice(`Exported ${rows.length} player results.`)
  }catch(failure){if(alive.current)setError(duelError(failure))}finally{if(alive.current)setExporting(false)}
 }
 return <section className="duel-results" aria-labelledby="duel-results-title">
  <header className="duel-heading"><div><span className="eyebrow">COMPETITION HISTORY</span><h2 id="duel-results-title">CLI Duel results</h2><p>Filter finished matches and export one row per player.</p></div><button className="secondary" onClick={onBack}>Back to duels</button></header>
  <form onSubmit={apply} className="duel-result-filters">
   <div className="duel-result-fields">
    <label>Match title<input maxLength={160} value={draft.title} onChange={e=>field('title',e.target.value)} placeholder="Search match titles"/></label>
    <label>Class / section<select aria-label="Class / section" value={draft.classId} onChange={e=>field('classId',e.target.value)}><option value="">All classes</option>{classes.map(c=><option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
    <label>Player name<input maxLength={200} value={draft.player} onChange={e=>field('player',e.target.value)} placeholder="Search player names"/></label>
    <label>Match status<select aria-label="Match status" value={draft.status} onChange={e=>field('status',e.target.value)}><option value="">All finished matches</option><option value="completed">Completed</option><option value="cancelled">Cancelled</option><option value="voided">Voided</option></select></label>
    <label>Created from<input type="date" value={draft.from} onChange={e=>field('from',e.target.value)}/></label>
    <label>Created through<input type="date" value={draft.until} onChange={e=>field('until',e.target.value)}/></label>
   </div>
   <p className="muted">Dates use your local time zone and include the entire end date. Class and player filters select individual player rows.</p>
   <div className="duel-actions"><button className="primary" disabled={loading||exporting}>Apply filters</button><button type="button" className="secondary" onClick={reset} disabled={exporting}>Reset filters</button></div>
  </form>
  {error&&<p role="alert">{error} <button className="secondary" onClick={()=>{setError('');setLoading(true);setRetry(n=>n+1)}} disabled={loading||exporting}>Retry results</button></p>}
  {notice&&<p role="status">{notice}</p>}
  <div className="duel-result-toolbar"><p role="status">{loading?'Loading results…':data?`${data.total} matching player result${data.total===1?'':'s'}`:'Results unavailable.'}</p><button className="primary" onClick={()=>void download()} disabled={loading||exporting||!data?.total}>{exporting?'Exporting…':'Export CSV'}</button></div>
  {data&&!loading&&(data.rows.length?<>
   <div className="duel-result-table" role="region" aria-label="Filtered CLI Duel results" tabIndex={0}><table><thead><tr>{['Match','Player / class','Opponent','Score','Rank','HP','Active time','Finished','Winner / outcome'].map(name=><th key={name} scope="col">{name}</th>)}</tr></thead><tbody>{data.rows.map(row=><tr key={row.participantId}>
    <td><strong>{row.matchTitle}</strong><small>{row.status} · {resultDate(row.createdAt)}</small></td><td><strong>{row.playerName}</strong><small>{row.className||'No class recorded'}</small></td><td>{row.opponentName}</td><td>{row.scorePoints} / {row.maximumPoints}<small>{row.percentage}%</small></td><td>{row.placement??'—'}</td><td>{row.hp} / {row.maximumHp}</td><td>{row.elapsedMs==null?'—':`${resultSeconds(row.elapsedMs)} s`}</td><td>{resultDate(row.finishedAt)||'—'}</td><td>{row.winnerName||'—'}<small>{row.outcome}</small></td>
   </tr>)}</tbody></table></div>
   <nav className="duel-result-toolbar" aria-label="Result pages"><button className="secondary" disabled={offset===0||exporting} onClick={()=>page(Math.max(0,offset-PAGE_SIZE))}>Previous results</button><span>{offset+1}–{offset+data.rows.length} of {data.total}</span><button className="secondary" disabled={offset+data.rows.length>=data.total||exporting} onClick={()=>page(offset+PAGE_SIZE)}>Next results</button></nav>
  </>:<p>No player results match these filters.</p>)}
 </section>
}
