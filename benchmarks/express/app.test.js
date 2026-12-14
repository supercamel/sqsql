import { test } from 'node:test'
import assert from 'node:assert/strict'
import { once } from 'node:events'
import { createPool, createServerForBooks } from './app.js'

const dune = { id: 42, title: 'Dune', year: 1965 }

async function start(t, pool) {
  const server = createServerForBooks(pool)
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(() => {
    server.close()
    server.closeAllConnections()
  })
  return (path, opts) => fetch(`http://127.0.0.1:${server.address().port}${path}`, opts)
}

test('bounds, headers, status codes, SQL parameters and connection release', async t => {
  const seen = [], released = []
  const get = await start(t, {
    async connect() {
      return {
        async query(text, args) {
          seen.push([text, args])
          if (args[0] === 44) throw new Error('offline')
          return { rows: args[0] === 42 ? [dune] : [] }
        },
        release(error) { released.push(error?.message) },
      }
    },
  })
  const ping = await get('/bench/ping')
  assert.equal(await ping.text(), JSON.stringify(dune))
  assert.equal(ping.headers.get('server-timing'), null)
  for (const id of ['0','00','042','1.0','1e2','-1','%20','%FF','100000','1%0A']) {
    assert.equal((await get('/bench/books/' + id)).status, 400, id)
  }
  assert.equal((await get('/bench/books/42', {method:'POST'})).status, 405)
  assert.equal((await get('/bench/books/42', {method:'POST', body:'x'})).status, 413)
  assert.equal(seen.length, 0)
  for (const [id, status] of [[42,200],[10001,404],[44,503],[42,200]]) {
    const r = await get('/bench/books/' + id)
    assert.equal(r.status, status)
    assert.equal(r.headers.get('cache-control'), 'no-store')
    if (status !== 503) assert.match(r.headers.get('server-timing'), /^db;dur=\d+\.\d{3}$/)
    if (status === 200) assert.equal(await r.text(), JSON.stringify(dune))
    assert.deepEqual(seen.at(-1), ['SELECT id, title, year FROM public.books WHERE id = $1::integer', [id]])
  }
  assert.equal(seen.length, 4)
  assert.deepEqual(released, [undefined, undefined, 'offline', undefined])
})

test('the 25th lookup is rejected and a failed acquisition gives back its slot', async t => {
  const waiting = Promise.withResolvers()
  const busy = Promise.withResolvers()
  let count = 0
  const get = await start(t, {
    async connect() {
      if (++count === 24) busy.resolve()
      if (count <= 24) return waiting.promise
      return { async query() { return {rows:[dune]} }, release() {} }
    },
  })
  const jobs = Array.from({length:24}, () => get('/bench/books/42'))
  await busy.promise
  assert.equal((await get('/bench/books/42')).status, 503)
  assert.equal(count, 24)
  waiting.reject(new Error('offline'))
  for (const r of await Promise.all(jobs)) assert.equal(r.status, 503)
  assert.deepEqual(await (await get('/bench/books/42')).json(), dune)
})

test('live PostgreSQL fixture', { skip: process.env.BOOKS_TEST !== '1' }, async t => {
  const pool = createPool()
  t.after(() => pool.end())
  const get = await start(t, pool)
  assert.deepEqual(await (await get('/bench/books/42')).json(), dune)
  assert.deepEqual(await (await get('/bench/books/43')).json(), {id:43, title:'Book 43', year:1943})
  assert.equal((await get('/bench/books/10001')).status, 404)
})
