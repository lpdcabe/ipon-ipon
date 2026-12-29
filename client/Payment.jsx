import React,{useEffect,useState} from 'react'

async function prepare(file){
  if(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>10485760)
    throw Error('Choose a PNG, JPEG or WebP up to 10 MB.')
  const bitmap=await createImageBitmap(file)
  const canvas=document.createElement('canvas')
  const scale=Math.min(1,1200/Math.max(bitmap.width,bitmap.height))
  canvas.width=Math.round(bitmap.width*scale)
  canvas.height=Math.round(bitmap.height*scale)
  const ctx=canvas.getContext('2d')
  ctx.fillStyle='white'
  ctx.fillRect(0,0,canvas.width,canvas.height)
  ctx.drawImage(bitmap,0,0,canvas.width,canvas.height)
  bitmap.close()
  for(const quality of [.96,.86,.75]){
    const image=canvas.toDataURL('image/jpeg',quality)
    if(image.startsWith('data:image/jpeg;')&&image.length<=350000)return image
  }
  throw Error('Crop the image around the QR code and try again.')
}

export default function Payment({auth,id,admin,due}){
  const [image,setImage]=useState(null),[preview,setPreview]=useState(null)
  const [busy,setBusy]=useState(true),[error,setError]=useState('')
  async function request(action,entry=null){
    setBusy(true)
    setError('')
    try{
      const token=auth?(await auth.getSession()).data.session?.access_token:id
      const response=await fetch('/api/payment',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,entry})})
      const data=await response.json()
      if(!response.ok)throw Error(admin&&response.status===404?'Run migration 010 in Supabase to enable QR uploads.':data.error||'Payment QR unavailable.')
      setImage(data.image)
      setPreview(null)
    }catch(e){setError(e.message)}
    finally{setBusy(false)}
  }
  useEffect(()=>{request('read')},[])
  async function choose(e){
    const file=e.target.files[0]
    if(!file)return
    e.target.value=''
    setBusy(true)
    setPreview(null)
    setError('')
    try{setPreview(await prepare(file))}
    catch(e){setError(e.message)}
    finally{setBusy(false)}
  }
  return <article className="payment">
    <small>OUTSTANDING TICKETS</small>
    <h2>{due}</h2>
    {error&&<p role="alert">{error}</p>}
    {busy?<p role="status">Loading payment QR…</p>:preview||image?<div>
      <h3>{preview?'Preview · Only you can see this':'Scan to pay'}</h3>
      <img src={preview||image} alt="Group payment QR code"/>
      {preview?<><p>Check the recipient in your payment app before publishing.</p>
        <button onClick={()=>request('publish',preview)}>Publish to group</button>
        <button className="plain" onClick={()=>setPreview(null)}>Cancel</button></>:<>
        <a download="ipon-qr.jpg" href={image}>Download QR code</a>
        <p>Scan or import the QR in your payment app. Verify the recipient and amount before sending. IPON does not automatically confirm payments.</p></>}
    </div>:!error&&<p>{admin?'Upload a payment QR for your group.':'Your admin hasn’t added a payment QR yet.'}</p>}
    {admin&&!busy&&!preview&&<div className="qr-edit">
      <label>{image?'Replace':'Upload'} QR code<input type="file" accept="image/png,image/jpeg,image/webp" onChange={choose}/></label>
      {image&&<button className="plain" onClick={()=>window.confirm('Remove the QR code for everyone in this group?')&&request('clear')}>Remove QR code</button>}
    </div>}
  </article>
}
