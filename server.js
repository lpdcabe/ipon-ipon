import app from './api/index.js'
import express from 'express'
import {createServer} from 'node:http'
import {fileURLToPath} from 'node:url'
const {PORT}=process.env
const demo=process.argv.includes('--demo')
const server=createServer(app)
const dev=process.argv.includes('--dev')
if(dev){
  const {createServer:createViteServer}=await import('vite')
  const vite=await createViteServer({
    root:fileURLToPath(new URL('./client',import.meta.url)),
    server:{middlewareMode:true,hmr:{server}}
  })
  app.use(vite.middlewares)
}else{
  app.use(express.static(fileURLToPath(new URL('./client/dist',import.meta.url))))
}
const port=Number(PORT||(demo?3001:3000))
server.listen(port,demo||dev?'127.0.0.1':process.env.HOST||'127.0.0.1',()=>{
  console.log(dev?'IPON development server at http://127.0.0.1:'+port:'IPON listening on port '+port)
})
