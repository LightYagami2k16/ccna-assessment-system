import {useEffect,useId,useRef,useState} from 'react'
import {duelCandidateKey} from '../services/cliDuelSync'
import {searchDuelCandidates} from '../services/cliDuelCandidates'

export default function CliDuelPlayerSelect({slot,candidates,value,search,onSearch,onChange,opponentId}){
 const id=useId(),input=useRef(null),name=`Player ${slot+1}`
 const [open,setOpen]=useState(false),[active,setActive]=useState(-1)
 const matches=searchDuelCandidates(candidates,search),show=open&&Boolean(search.trim())
 const selected=candidates.find(item=>duelCandidateKey(item)===value)
 const activeOption=show&&matches[active]&&matches[active].studentId!==opponentId?`${id}-option-${active}`:undefined
 useEffect(()=>{if(activeOption)document.getElementById(activeOption)?.scrollIntoView({block:'nearest'})},[activeOption])
 function choose(item){if(item.studentId===opponentId)return;onChange(duelCandidateKey(item));onSearch(item.displayName||'');setOpen(false);setActive(-1)}
 function edit(text){onSearch(text);onChange('');setActive(-1);setOpen(true)}
 function keyDown(event){
  if(event.key==='Escape'){event.preventDefault();setOpen(false);setActive(-1);return}
  if(event.key==='ArrowDown'||event.key==='ArrowUp'){
   if(!search.trim())return
   event.preventDefault();setOpen(true)
   const available=matches.map((item,index)=>item.studentId===opponentId?-1:index).filter(index=>index>=0)
   if(!available.length){setActive(-1);return}
   const current=available.indexOf(active),step=event.key==='ArrowDown'?1:-1
   setActive(available[current<0?(step>0?0:available.length-1):(current+step+available.length)%available.length]);return
  }
  if(event.key==='Enter'&&show){event.preventDefault();const item=activeOption?matches[active]:matches.find(item=>item.studentId!==opponentId);if(item)choose(item)}
 }
 return <section className="duel-player-selection" aria-label={`${name} selection`} onBlur={event=>{if(!event.currentTarget.contains(event.relatedTarget)){setOpen(false);setActive(-1)}}}>
  <h4>{name}</h4>
  <div className="duel-player-autocomplete">
   <label htmlFor={`${id}-input`}>Search student name</label>
   <div className="duel-player-search-input">
    <input id={`${id}-input`} ref={input} role="combobox" aria-label={name} aria-autocomplete="list" aria-haspopup="listbox" aria-expanded={show} aria-controls={show?`${id}-list`:undefined} aria-activedescendant={activeOption} aria-describedby={`${id}-status`} placeholder="Type a student's name" required value={search} maxLength={200} autoComplete="off" spellCheck="false" onChange={event=>edit(event.target.value)} onFocus={()=>setOpen(true)} onKeyDown={keyDown}/>
    {search&&<button type="button" className="duel-player-clear" aria-label={`Clear ${name}`} onMouseDown={event=>event.preventDefault()} onClick={()=>{edit('');setOpen(false);input.current?.focus()}}>×</button>}
   </div>
   {show&&<div className="duel-player-options" id={`${id}-list`} role="listbox" aria-label={`${name} matching students`}>
    {matches.length?matches.map((item,index)=><button type="button" role="option" id={`${id}-option-${index}`} key={duelCandidateKey(item)} aria-selected={active===index} tabIndex={-1} disabled={item.studentId===opponentId} title={item.studentId===opponentId?'Already selected for the other player':undefined} onMouseDown={event=>event.preventDefault()} onClick={()=>choose(item)}><strong>{item.displayName}</strong>{item.className&&<> <small>{item.className}</small></>}</button>):<p>No students match this name.</p>}
   </div>}
  </div>
  <p id={`${id}-status`} className="duel-player-search-status" role="status">{selected?`Selected: ${selected.displayName}${selected.className?` · ${selected.className}`:''}`:search.trim()?'Choose a matching student to confirm.':"Start typing a student's name."}</p>
 </section>
}
