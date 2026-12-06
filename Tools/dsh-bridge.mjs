#!/usr/bin/env node
/**
 * dsh-bridge —— 让手机访问只监听本机的 DeepSeek Harness。
 *
 * 桌面版 DSH 只绑定 127.0.0.1，并且每次启动都会换访问 token。
 * 这个桥接做三件事：
 *   1. 自动发现本机正在运行的 DSH 端口；
 *   2. 在局域网地址上监听，把 HTTP 与 WebSocket 原样转发给它；
 *   3. 提供 /pair，用固定口令换一个 30 天有效的签名 cookie。
 *
 * 用法：
 *   node dsh-bridge.mjs --code 你的口令
 *   node dsh-bridge.mjs --code 你的口令 --port 3080 --target http://127.0.0.1:57918
 */

import { createHash, createHmac, timingSafeEqual } from 'node:crypto'
import { execSync } from 'node:child_process'
import { readFileSync, existsSync } from 'node:fs'
import { createServer, request as httpRequest } from 'node:http'
import { connect as netConnect } from 'node:net'
import { homedir, networkInterfaces } from 'node:os'
import { join } from 'node:path'

// ---------- 参数 ----------

function parseArgs(argv) {
  const args = { code: process.env.DSH_BRIDGE_CODE ?? '', port: 3080, days: 30, host: '0.0.0.0', target: '' }
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i]
    const next = () => {
      const value = argv[i + 1]
      if (value === undefined) throw new Error(`缺少 ${flag} 的值`)
      i += 1
      return value
    }
    switch (flag) {
      case '--code': args.code = next(); break
      case '--port': args.port = Number(next()); break
      case '--days': args.days = Number(next()); break
      case '--host': args.host = next(); break
      case '--target': args.target = next(); break
      case '-h':
      case '--help': args.help = true; break
      default:
        if (flag.startsWith('--')) throw new Error(`未知参数 ${flag}`)
    }
  }
  return args
}

function usage() {
  console.log(`dsh-bridge —— 把本机 DSH 暴露到局域网，并提供固定口令配对

用法：
  node dsh-bridge.mjs --code <口令> [选项]

选项：
  --code <口令>      必填，手机配对时填同一个口令
  --port <端口>      桥接监听端口，默认 3080
  --host <地址>      桥接监听地址，默认 0.0.0.0
  --target <url>     手动指定 DSH 地址，默认自动发现
  --days <天数>      cookie 有效期，默认 30
  -h, --help         显示帮助
`)
}

// ---------- 读取 DSH 凭据 ----------

function dshHome() {
  return process.env.DSH_HOME ?? join(homedir(), '.dsh')
}

function readBrowserSecret() {
  const path = join(dshHome(), '.credentials.yaml')
  if (!existsSync(path)) {
    throw new Error(`找不到 ${path}，请先启动一次 DSH 桌面版`)
  }
  const yaml = readFileSync(path, 'utf8')
  const block = /client-connection\/browser-session:([\s\S]*?)(?=\n {2}\S|$)/.exec(yaml)
  if (!block) throw new Error('凭据里没有 client-connection/browser-session，请先打开一次 DSH 界面')
  const secret = /secret:\s*(\S+)/.exec(block[1])
  if (!secret) throw new Error('browser-session 记录缺少 secret')
  return secret[1]
}

function decodeBase64Url(text) {
  const padded = text.replaceAll('-', '+').replaceAll('_', '/') + '='.repeat((4 - (text.length % 4)) % 4)
  return Buffer.from(padded, 'base64')
}

const b64u = buffer => Buffer.from(buffer).toString('base64')
  .replaceAll('+', '-')
  .replaceAll('/', '_')
  .replace(/=+$/u, '')

// ---------- 发现 DSH 端口 ----------

function localListeningPorts() {
  const ports = new Set()
  let output = ''
  try {
    output = execSync('netstat -ano -p TCP', { encoding: 'utf8', windowsHide: true })
  } catch {
    return []
  }
  for (const line of output.split(/\r?\n/)) {
    const match = /^\s*TCP\s+127\.0\.0\.1:(\d+)\s+\S+\s+LISTENING/iu.exec(line)
    if (match) ports.add(Number(match[1]))
  }
  return [...ports]
}

function probeDsh(port, timeout = 400) {
  return new Promise(resolve => {
    const req = httpRequest({ host: '127.0.0.1', port, path: '/', method: 'GET', timeout }, res => {
      let body = ''
      res.setEncoding('utf8')
      res.on('data', chunk => { if (body.length < 512) body += chunk })
      res.on('end', () => {
        resolve(res.statusCode === 401 && /dsh web authentication required/iu.test(body))
      })
    })
    req.on('error', () => resolve(false))
    req.on('timeout', () => { req.destroy(); resolve(false) })
    req.end()
  })
}

async function discoverDshTarget() {
  const ports = localListeningPorts()
  const results = await Promise.all(ports.map(async port => ({ port, ok: await probeDsh(port) })))
  const hits = results.filter(item => item.ok).map(item => item.port)
  if (hits.length === 0) return null
  return { host: '127.0.0.1', port: hits[0] }
}

// ---------- cookie ----------

function signCookie({ secret, authority, days }) {
  const issuedAt = Date.now()
  const expiresAt = issuedAt + days * 24 * 60 * 60 * 1000
  const payload = { version: 1, authority, issuedAt, expiresAt }
  const body = b64u(Buffer.from(JSON.stringify(payload), 'utf8'))
  const signature = b64u(createHmac('sha256', secret).update(body).digest())
  const name = 'dsh-auth-' + b64u(createHash('sha256').update(authority).digest())
  return { cookie: `${name}=v1.${body}.${signature}`, expiresAt }
}

function safeEqual(a, b) {
  const left = Buffer.from(a, 'utf8')
  const right = Buffer.from(b, 'utf8')
  if (left.byteLength !== right.byteLength) return false
  return timingSafeEqual(left, right)
}

function json(res, status, body) {
  const payload = JSON.stringify(body)
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(payload),
    'cache-control': 'no-store',
  })
  res.end(payload)
}

async function readBody(req, limit = 64 * 1024) {
  const chunks = []
  let size = 0
  for await (const chunk of req) {
    size += chunk.length
    if (size > limit) throw new Error('请求体过大')
    chunks.push(chunk)
  }
  const text = Buffer.concat(chunks).toString('utf8')
  return text.length === 0 ? {} : JSON.parse(text)
}

// ---------- 主流程 ----------

async function main() {
  let args
  try {
    args = parseArgs(process.argv.slice(2))
  } catch (error) {
    console.error('参数错误：' + error.message)
    usage()
    process.exit(1)
  }
  if (args.help) { usage(); process.exit(0) }
  if (!args.code) { console.error('必须提供 --code <口令>'); usage(); process.exit(1) }

  const secret = decodeBase64Url(readBrowserSecret())
  if (secret.byteLength !== 32) {
    console.error('凭据里的 secret 长度不是 32 字节')
    process.exit(1)
  }

  let target
  if (args.target) {
    const url = new URL(args.target)
    target = { host: url.hostname, port: Number(url.port || 80), authority: `${url.hostname}:${url.port || 80}` }
  } else {
    console.log('正在发现本机 DSH 端口…')
    const found = await discoverDshTarget()
    if (!found) {
      console.error('没有发现正在运行的 DSH。请先打开 DeepSeek Harness 桌面版，或用 --target 指定地址。')
      process.exit(1)
    }
    target = { ...found, authority: `${found.host}:${found.port}` }
  }

  const failures = new Map()

  const server = createServer(async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', 'http://bridge.local')

      if (req.method === 'GET' && url.pathname === '/health') {
        json(res, 200, { ok: true, service: 'dsh-bridge', target: target.authority })
        return
      }

      if (req.method === 'POST' && url.pathname === '/pair') {
        const remote = req.socket.remoteAddress ?? 'unknown'
        const record = failures.get(remote) ?? { count: 0, until: 0 }
        if (record.until > Date.now()) {
          json(res, 429, { error: '尝试次数过多，请稍后再试' })
          return
        }
        const body = await readBody(req)
        const code = typeof body.code === 'string' ? body.code : ''
        if (!safeEqual(code, args.code)) {
          record.count += 1
          if (record.count >= 5) { record.until = Date.now() + 60_000; record.count = 0 }
          failures.set(remote, record)
          console.log(`[${new Date().toISOString()}] 口令错误 ${remote}`)
          json(res, 403, { error: '口令不正确' })
          return
        }
        failures.delete(remote)
        const signed = signCookie({ secret, authority: target.authority, days: args.days })
        console.log(`[${new Date().toISOString()}] 配对成功 ${remote}，${args.days} 天有效`)
        json(res, 200, { cookie: signed.cookie, expiresAt: signed.expiresAt, authority: target.authority })
        return
      }

      proxyHttp(req, res, target)
    } catch (error) {
      console.error('请求处理失败:', error)
      try { json(res, 500, { error: '服务器内部错误' }) } catch { /* 已发送 */ }
    }
  })

  server.on('upgrade', (req, socket, head) => {
    const upstream = netConnect(target.port, target.host, () => {
      const headers = { ...req.headers, host: target.authority }
      let raw = `${req.method} ${req.url} HTTP/1.1\r\n`
      for (const [key, value] of Object.entries(headers)) {
        if (value === undefined) continue
        if (Array.isArray(value)) value.forEach(item => { raw += `${key}: ${item}\r\n` })
        else raw += `${key}: ${value}\r\n`
      }
      raw += '\r\n'
      upstream.write(raw)
      if (head?.length) upstream.write(head)
      socket.pipe(upstream).pipe(socket)
    })
    upstream.on('error', () => socket.destroy())
    socket.on('error', () => upstream.destroy())
  })

  server.listen(args.port, args.host, () => {
    const addresses = Object.values(networkInterfaces())
      .flat()
      .filter(item => item && item.family === 'IPv4' && !item.internal)
      .map(item => item.address)

    console.log('')
    console.log('  DSH Bridge 已启动')
    console.log('  ─────────────────────────────')
    console.log(`  DSH 目标：  ${target.authority}`)
    console.log(`  监听：      http://${args.host}:${args.port}`)
    console.log(`  手机填：    ${addresses[0] ?? '<本机局域网地址>'}`)
    console.log(`  口令：      ${args.code}`)
    console.log(`  有效期：    ${args.days} 天`)
    console.log('')
    console.log('  手机端“主机地址”填上面这一行，“DSH 端口”与“配对端口”都填 ' + args.port)
    console.log('  按 Ctrl+C 停止。')
    console.log('')
  })

  server.on('error', error => {
    console.error('启动失败：' + error.message)
    process.exit(1)
  })
}

const HOP_BY_HOP = new Set([
  'connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization',
  'te', 'trailer', 'transfer-encoding', 'upgrade',
])

function proxyHttp(req, res, target) {
  const headers = {}
  for (const [key, value] of Object.entries(req.headers)) {
    if (value === undefined || HOP_BY_HOP.has(key.toLowerCase())) continue
    headers[key] = value
  }
  headers.host = target.authority

  const upstream = httpRequest({
    host: target.host,
    port: target.port,
    method: req.method,
    path: req.url,
    headers,
  }, response => {
    const responseHeaders = {}
    for (const [key, value] of Object.entries(response.headers)) {
      if (value === undefined || HOP_BY_HOP.has(key.toLowerCase())) continue
      responseHeaders[key] = value
    }
    res.writeHead(response.statusCode ?? 502, responseHeaders)
    response.pipe(res)
  })

  upstream.on('error', error => {
    console.error('转发失败:', error.message)
    if (!res.headersSent) {
      res.writeHead(502, { 'content-type': 'text/plain; charset=utf-8' })
      res.end('DSH 没有响应：' + error.message)
    } else {
      res.end()
    }
  })

  req.pipe(upstream)
}

main()
