import React,{useState} from 'react'

export default function PagedList({rows,label,children,initialIndex=0,resetKey}){
  const [size,setSize]=useState(5)
  const [offset,setOffset]=useState(Math.max(0,initialIndex))
  const [previous,setPrevious]=useState(resetKey)
  if(previous!==resetKey){
    setPrevious(resetKey)
    setOffset(0)
  }
  const pages=Math.max(1,Math.ceil(rows.length/size))
  const page=Math.min(Math.floor(offset/size),pages-1)
  const start=page*size
  const end=Math.min(start+size,rows.length)
  return <>
    {rows.length>0&&<div className="pager" role="group" aria-label={label+' pagination'}>
      <span aria-live="polite">{start+1}–{end} of {rows.length}</span>
      <label>Per page <select value={size} onChange={e=>{
        setOffset(start)
        setSize(Number(e.target.value))
      }}>{[5,10,20].map(n=><option key={n}>{n}</option>)}</select></label>
      {pages>1&&<div>
        <button type="button" disabled={!page} onClick={()=>setOffset(start-size)}>Previous</button>
        <span>Page {page+1} of {pages}</span>
        <button type="button" disabled={page===pages-1} onClick={()=>setOffset(end)}>Next</button>
      </div>}
    </div>}
    {rows.slice(start,end).map(children)}
  </>
}
