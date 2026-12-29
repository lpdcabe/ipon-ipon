import React,{useEffect,useRef,useState} from 'react'
import machine from './machine.svg?raw'

const reduced=()=>matchMedia('(prefers-reduced-motion: reduce)').matches
let audio
function tone(frequency,duration,volume){
  if(!audio||localStorage.getItem('ipon-mute')==='yes')return
  const osc=audio.createOscillator(), gain=audio.createGain()
  const now=audio.currentTime
  osc.frequency.value=frequency
  gain.gain.setValueAtTime(volume,now)
  gain.gain.exponentialRampToValueAtTime(.0001,now+duration)
  osc.connect(gain).connect(audio.destination)
  osc.start();osc.stop(now+duration)
}

export function startDraw(){
  try{
    if(localStorage.getItem('ipon-mute')!=='yes'){
      audio??=new AudioContext()
      audio.resume().catch(()=>{})
    }
  }catch{/* Silent fallback for browsers without Web Audio */}
  return performance.now()
}

export function Sound(){
  const [muted,setMuted]=useState(localStorage.getItem('ipon-mute')==='yes')
  return <button className="copy plain" aria-label="Mute sound effects" aria-pressed={muted} onClick={()=>{
    localStorage.setItem('ipon-mute',muted?'no':'yes')
    setMuted(!muted)
  }}>{muted?'🔇':'🔊'}</button>
}

export const drawDuration=()=>reduced()?0:2200

function Mixing(){
  const root=useRef(null)
  useEffect(()=>{
    if(reduced())return
    const balls=Array.from(root.current.querySelectorAll('.balls > g'),(el,i)=>{
      const {e,f}=el.transform.baseVal.consolidate().matrix
      return {el,x:e-170,y:f-125,vx:Math.cos(i*5)*4,vy:Math.sin(i*3)*4}
    })
    let frame,last=0,tick=0
    function move(now){
      const dt=Math.min(1.4,(now-last)/16.67)
      last=now
      if(now>tick){tone(360+Math.random()*480,.045,.045);tick=now+100}
      for(const b of balls){
        b.vx=(b.vx-b.y*.005*dt)*.98
        b.vy=(b.vy+(.16+b.x*.005)*dt)*.98
        b.x+=b.vx*dt;b.y+=b.vy*dt
      }
      for(let i=0;i<balls.length;i++){
        const a=balls[i]
        for(const b of balls.slice(i+1)){
          const dx=b.x-a.x,dy=b.y-a.y,d=Math.hypot(dx,dy)||1
          if(d>=46)continue
          const nx=dx/d,ny=dy/d,shift=(46-d)/2
          const impulse=Math.max(0,(a.vx-b.vx)*nx+(a.vy-b.vy)*ny)
          a.x-=nx*shift;a.y-=ny*shift;b.x+=nx*shift;b.y+=ny*shift
          a.vx-=nx*impulse;a.vy-=ny*impulse;b.vx+=nx*impulse;b.vy+=ny*impulse
        }
        const r=Math.hypot(a.x,a.y)
        if(r>82){
          const nx=a.x/r,ny=a.y/r
          const bounce=Math.max(0,a.vx*nx+a.vy*ny)*1.85
          a.x=82*nx;a.y=82*ny;a.vx-=bounce*nx;a.vy-=bounce*ny
        }
        a.el.setAttribute('transform',`translate(${170+a.x} ${125+a.y}) rotate(${now*.25+i*31}) scale(.9)`)
      }
      frame=requestAnimationFrame(move)
    }
    frame=requestAnimationFrame(move)
    return ()=>cancelAnimationFrame(frame)
  },[])
  return <div className="machine" ref={root} dangerouslySetInnerHTML={{__html:machine}}/>
}

function Celebration(){
  const ref=useRef(null)
  useEffect(()=>{
    tone(880,.38,.09);tone(1320,.55,.055)
    if(reduced())return
    for(const piece of ref.current.children){
      const x=Math.random()*370-185
      piece.animate([
        {transform:'translate(0,0)',opacity:1},
        {transform:`translate(${x*.7}px,-110px) rotate(250deg)`,offset:.36,opacity:1},
        {transform:`translate(${x}px,260px) rotate(730deg)`,opacity:0}
      ],{duration:1000+Math.random()*850,easing:'ease-out'})
    }
  },[])
  return <div className="confetti" ref={ref} aria-hidden="true">{Array.from({length:58},(_,i)=><i key={i}/>)}</div>
}

export function Raffle({draw,close,save}){
  const modal=useRef(null)
  useEffect(()=>{modal.current.showModal()},[])
  return <dialog ref={modal} className="raffle" aria-label="Raffle" onCancel={e=>draw.amount?close():e.preventDefault()}>
    <small>{draw.preview?'ADMIN PREVIEW':'WEEK '+draw.week}</small>
    {draw.amount?<><Celebration/><div className="prize">{draw.amount/20}</div>
      <h1>₱{draw.amount.toLocaleString('en-US')}</h1>
      {draw.preview?<><p>Sample only. No tickets used or notifications sent.</p><button onClick={close}>Close preview</button></>:
      <><p>Set this amount aside in your own savings.</p>
      <button onClick={save}>Mark as saved</button><button className="plain" onClick={close}>Save later</button></>}
    </>:<><Mixing/><h2 role="status">Mixing tickets…</h2></>}
  </dialog>
}
