export function searchDuelCandidates(candidates,search=''){
 const query=search.trim().toLocaleLowerCase()
 return query?candidates.filter(item=>String(item.displayName||'').toLocaleLowerCase().includes(query)):[]
}
