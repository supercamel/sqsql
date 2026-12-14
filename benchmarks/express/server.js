import { createPool, createServerForBooks } from './app.js'

const port = Number(process.env.BOOKS_PORT ?? 18081)
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid BOOKS_PORT')

const pool = createPool()
const server = createServerForBooks(pool, process.env.BOOKS_WWW)
server.listen(port, '127.0.0.1')
function stop() {
  server.close(() => pool.end())
}
process.once('SIGTERM', stop)
process.once('SIGINT', stop)
