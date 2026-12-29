export const weekMs=7*86400000
export function schedule(start,draws,week){
  let run=0,best=0,current=0
  const first=Date.parse(start+'T00:00:00+08:00')
  const weeks=Array.from({length:52},(_,i)=>{
    const no=i+1,time=first+i*weekMs,d=draws.find(d=>d.week===no)
    const saved=d?.saved && Date.parse(d.saved)
    const onTime=Boolean(saved && saved>=time && saved<time+weekMs)
    run=onTime?run+1:0
    best=Math.max(best,run)
    if(no<week||no===week&&(onTime||Date.now()>=time+weekMs))current=run
    return {no,time,amount:d?.amount,status:d?.saved?(onTime?'Saved':'Late'):d?'Pending':no<=week?'Ready':'Locked'}
  })
  return {weeks,current,best}
}
