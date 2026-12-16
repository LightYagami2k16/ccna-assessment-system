import {useEffect,useState} from 'react'
import {prepareDuelHistoryAction,confirmDuelHistoryAction,duelError} from '../services/cliDuelService'
import LibraryItemDialog from './LibraryItemDialog'

export default function CliDuelConfirmDialog({action,competitionId=null,title='',onClose,onComplete}){
 const [scope,setScope]=useState('own'),[preview,setPreview]=useState(null),[canClearAll,setCanClearAll]=useState(false)
 const [code,setCode]=useState(''),[reason,setReason]=useState(''),[loading,setLoading]=useState(true),[busy,setBusy]=useState(false),[error,setError]=useState(''),[retry,setRetry]=useState(0)
 useEffect(()=>{
  let cancelled=false
  prepareDuelHistoryAction(action,scope,competitionId).then(data=>{if(!cancelled){setPreview(data);setCanClearAll(Boolean(data.canClearAll));setLoading(false)}}).catch(failure=>{if(!cancelled){setError(duelError(failure));setLoading(false)}})
  return()=>{cancelled=true}
 },[action,scope,competitionId,retry])
 function close(){if(!busy)onClose()}
 function reload(nextScope=scope){setScope(nextScope);setPreview(null);setCode('');setError('');setLoading(true);setRetry(n=>n+1)}
 const valid=Boolean(preview?.matchCount&&code===preview.code&&!loading&&!busy)
 async function confirm(event){
  event.preventDefault();if(!valid)return
  setBusy(true);setError('')
  try{const result=await confirmDuelHistoryAction(preview.token,code,action==='cancel'?reason||'Cancelled by host.':undefined);onComplete(result)}catch(failure){setError(duelError(failure));setBusy(false)}
 }
 return <LibraryItemDialog open title={action==='cancel'?'Cancel CLI Duel match':'Clear CLI Duel history'} onClose={close} busy={busy} eyebrow="CONFIRM ACTION" footer={null}>
  <form className="duel-history-confirm" onSubmit={confirm}>
   {action==='cancel'?<p>Cancel <strong>{preview?.matchTitle||title}</strong>? Both players will stop. The cancelled match stays in history.</p>:<>
    {canClearAll&&<label>History scope<select aria-label="History scope" value={scope} onChange={e=>reload(e.target.value)} disabled={busy||loading}><option value="own">My hosted matches</option><option value="all">All hosts</option></select></label>}
    {scope==='all'&&<p className="duel-history-warning">This scope includes ended matches from every host and their students.</p>}
    <p>This permanently removes completed, cancelled and voided matches, including their results, command logs and reviews, from your history and the students’ CLI Duel history.</p>
   </>}
   {loading&&<p role="status">Preparing confirmation…</p>}
   {preview&&<>
    <div className="duel-history-summary"><strong>{preview.matchCount} {preview.matchCount===1?'match':'matches'} · {preview.playerCount} player {preview.playerCount===1?'record':'records'}</strong>{action==='clear'&&<p>{preview.protectedCount} ongoing {preview.protectedCount===1?'match':'matches'} will be kept, including waiting, countdown and paused matches. Only the entries counted above will be deleted.</p>}</div>
    {preview.matchCount>0?<>
     {action==='cancel'&&<label>Reason (optional)<input maxLength={500} value={reason} onChange={e=>setReason(e.target.value)} disabled={busy}/></label>}
     <p>Enter this four-digit code to continue. It expires in five minutes.</p><div className="duel-confirmation-code" data-testid="duel-confirmation-code">{preview.code}</div>
     <label>Confirmation code<input inputMode="numeric" autoComplete="off" pattern="[0-9]{4}" maxLength={4} value={code} onChange={e=>setCode(e.target.value.replace(/\D/g,'').slice(0,4))} disabled={busy}/></label>
    </>:<p>No ended matches are available to clear in this scope.</p>}
   </>}
   {error&&<p role="alert">{error}</p>}
   <div className="duel-actions"><button type="button" className="secondary" disabled={busy} onClick={close}>{action==='cancel'?'Keep match':'Keep history'}</button>{error&&<button type="button" className="secondary" disabled={busy||loading} onClick={()=>reload()}>Get new code</button>}<button className="danger" disabled={!valid}>{busy?'Processing…':action==='cancel'?'Confirm cancellation':'Permanently clear history'}</button></div>
  </form>
 </LibraryItemDialog>
}
