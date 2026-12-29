export const weekMs=7*86400000
export function schedule(start,draws,week,opens,available=week){
  let run=0,best=0,current=0
  const first=Date.parse(start+'T00:00:00+08:00')
  const weeks=Array.from({length:52},(_,i)=>{
    const no=i+1,time=opens?Date.parse(opens[i]):first+i*weekMs,d=draws.find(d=>d.week===no)
    const deadline=opens?Date.parse(opens[i+1]):time+weekMs
    const saved=Date.parse(d?.set_aside||d?.saved)
    const onTime=Boolean(saved && saved<deadline)
    run=onTime?run+1:0
    best=Math.max(best,run)
    if(no<week||no===week&&(onTime||Date.now()>=deadline))current=run
    return {no,time,amount:d?.amount,status:d?.saved?(onTime?'Paid':'Late'):d?.set_aside?'Saved':d?'Drawn':no<=available?'Ready':'Locked'}
  })
  return {weeks,current,best}
}
