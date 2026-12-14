import express from 'express'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { createServer } from 'node:http'
import { Pool } from 'pg'

const sql = 'SELECT id, title, year FROM public.books WHERE id = $1::integer'
const headers = {
  'Cache-Control': 'no-store',
  'X-Frame-Options': 'DENY',
  'Content-Security-Policy': "default-src 'self'; base-uri 'none'; object-src 'none'; form-action 'self'; frame-ancestors 'none'",
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Cross-Origin-Resource-Policy': 'same-origin',
  'Cross-Origin-Opener-Policy': 'same-origin',
}

export function createPool() {
  const pool = new Pool({ max: 8, connectionTimeoutMillis: 3000, query_timeout: 3000 })
  pool.on('error', error => console.error('Idle database connection failed', error.code))
  return pool
}

export function createServerForBooks(pool, webRoot) {
  const app = express()
  app.disable('x-powered-by')
  app.disable('etag')
  app.enable('case sensitive routing')
  app.enable('strict routing')

  // Same burst, sustained rate and queue limits as the Go benchmark.
  let tokens = 3200
  let last = performance.now()
  let active = 0
  app.use((req, res, next) => {
    const now = performance.now()
    tokens = Math.min(3200, tokens + (now - last) * 3)
    last = now
    if (tokens < 1) return res.status(429).end()
    tokens--
    res.set(headers)
    if (req.headers['transfer-encoding'] || Number(req.headers['content-length'] ?? 0) !== 0) {
      return res.status(413).end()
    }
    if (req.method !== 'GET' && req.method !== 'HEAD') return res.status(405).end()
    next()
  })

  if (webRoot) {
    const index = readFileSync(join(webRoot, 'index.html'))
    const css = readFileSync(join(webRoot, 'style.css'))
    app.get(['/', '/index.html'], (req, res) => res.type('html').send(index))
    app.get('/style.css', (req, res) => res.type('css').send(css))
  }
  app.get('/bench/ping', (req, res) => {
    res.json({ id: 42, title: 'Dune', year: 1965 })
  })
  app.get('/bench/books/:id', async (req, res) => {
    const raw = req.params.id
    if (!/^[1-9][0-9]{0,4}$/.test(raw)) return res.status(400).end()
    if (active >= 24) return res.status(503).end()
    active++
    let client, failed
    try {
      client = await pool.connect()
      if (res.destroyed) return
      const start = performance.now()
      // No query name. pg sends an unnamed extended-protocol query every time.
      const { rows } = await client.query(sql, [Number(raw)])
      const ms = performance.now() - start
      res.set('Server-Timing', `db;dur=${ms.toFixed(3)}`)
      if (!rows.length) return res.status(404).end()
      res.json(rows[0])
    } catch (error) {
      failed = error
      if (!res.headersSent) res.status(503).end()
    } finally {
      active--
      client?.release(failed)
    }
  })
  app.use((req, res) => res.status(404).end())
  app.use((error, req, res, next) => res.status(error.status === 400 ? 400 : 500).end())

  const server = createServer({
    maxHeaderSize: 16384, headersTimeout: 10000,
    requestTimeout: 30000, keepAliveTimeout: 60000,
  }, app)
  server.maxRequestsPerSocket = 100
  return server
}
