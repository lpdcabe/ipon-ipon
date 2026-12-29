import {useEffect,useRef,useState} from 'react'
import {refreshTopic} from './topic.js'

export function useLiveUpdates(client,id,refresh){
  const [live,setLive]=useState(false)
  const current=useRef(refresh)
  current.current=refresh
  useEffect(()=>{
    let active=true,channel,timer,queued
    function update(){
      if(active&&!document.hidden&&navigator.onLine)current.current()
    }
    function schedule(){
      if(!active||queued)return
      queued=setTimeout(()=>{queued=null;update()},250)
    }
    function status(connected){
      if(!active)return
      setLive(connected)
      clearInterval(timer)
      timer=setInterval(update,connected?60000:15000)
      if(connected)schedule()
    }
    function offline(){status(false)}
    status(false)
    update()
    if(client){
      refreshTopic(id).then(topic=>{
        if(!active)return
        channel=client.channel(topic)
          .on('broadcast',{event:'refresh'},schedule)
          .subscribe(state=>status(state==='SUBSCRIBED'))
      }).catch(offline)
    }else if('BroadcastChannel' in window){
      channel=new BroadcastChannel('ipon-demo')
      channel.onmessage=schedule
      status(true)
    }
    window.addEventListener('online',schedule)
    window.addEventListener('offline',offline)
    window.addEventListener('focus',schedule)
    document.addEventListener('visibilitychange',schedule)
    return ()=>{
      active=false
      clearInterval(timer)
      clearTimeout(queued)
      window.removeEventListener('online',schedule)
      window.removeEventListener('offline',offline)
      window.removeEventListener('focus',schedule)
      document.removeEventListener('visibilitychange',schedule)
      if(channel){
        if(client)client.removeChannel(channel)
        else channel.close()
      }
    }
  },[client,id])
  return live
}
