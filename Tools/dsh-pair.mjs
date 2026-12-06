#!/usr/bin/env node
/**
 * dsh-pair —— DSH Remote 的配对服务。
 *
 * 用固定口令换取一个长期有效的 DSH Web 会话 cookie。
 * DSH 官方 token 每次重启都会变，这个服务让手机只需要保存口令。
 *
 * 用法：
 *   node dsh-pair.mjs --code 你的口令
 *   node dsh-pair.mjs --code 你的口令 --port 3081 --days 30
 *
 * 安全：口令只应在一台可信机器上运行，服务默认监听所有网卡的 3081 端口。
 * 建议只在局域网或 Tailscale 内可达。
 */

import { createHash, createHmac, timingSafeEqual, randomUUID } from 'node:crypto'
import { readFileSync, existsSync } from 'node:fs'
import { createServer } from 'node:http'
import { homedir } from 'node:os'
import { join } from 'node:path'

// ---------- 参数 ----------

function parseArgs(argv) {
  const args = { code: process.env.DSH_PAIR_CODE ?? '', port: 3081, days: 30, host: '0.0.0.0' }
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
      case '-h':
      case '--help': args.help = true; break
      default:
        if (flag.startsWith('--')) throw new Error(`未知参数 ${flag}`)
    }
  }
  return args
}

function usage() {
  console.log(`dsh-pair —— 为 DSH Remote 签发长期会话 cookie

用法：
  node dsh-pair.mjs --code <口令> [选项]

选项：
  --code <口令>     必填，手机端配对时填同一个口令
  --port <端口>     监听端口，默认 3081
  --host <地址>     监听地址，默认 0.0.0.0
  --days <天数>     cookie 有效期，默认 30（受 DSH 的 cookieMaxAgeDays 限制）
  -h, --help        显示帮助
`)
}

// ---------- 读取 DSH 凭据 ----------

function dshHome() {
  return process.env.DSH_HOME ?? join(homedir(), '.dsh')
}

function readBrowserSecret() {
  const path = join(dshHome(), '.credentials.yaml')
  if (!existsSync(path)) {
    throw new Error(`找不到 ${path}，请先启动一次 DSH，让它生成 browser-session 凭据`)
  }
  const yaml = readFileSync(path, 'utf8')
  const block = /client-connection\/browser-session:([\s\S]*?)(?=\n {2}\S|$)/.exec(yaml)
  if (!block) {
    throw new Error('凭据文件里没有 client-connection/browser-session，请先打开一次 DSH Web 界面')
  }
  const secret = /secret:\s*(\S+)/.exec(block[1])
  if (!secret) throw new Error('browser-session 记录缺少 secret')
  return secret[1]
}

// ---------- cookie 签发 ----------

const b64u = buffer => Buffer.from(buffer).toString('base64')
  .replaceAll('+', '-')
  .replaceAll('/', '_')
  .replace(/=+$/u, '')

function decodeBase64Url(text) {
  const padded = text.replaceAll('-', '+').replaceAll('_', '/') + '='.repeat((4 - (text.length % 4)) % 4)
  return Buffer.from(padded, 'base64')
}

/**
 * 与 DSH 的 BrowserAuth 完全一致的 cookie 格式：
 *   <name>=v1.<base64url(payload)>.<base64url(HMAC-SHA256(secret, payload))>
 */
function signCookie({ secret, authority, days }) {
  const issuedAt = Date.now()
  const expiresAt = issuedAt + days * 24 * 60 * 60 * 1000
  const payload = { version: 1, authority, issuedAt, expiresAt }
  const body = b64u(Buffer.from(JSON.stringify(payload), 'utf8'))
  const signature = b64u(createHmac('sha256', secret).update(body).digest())
  const name = 'dsh-auth-' + b64u(createHash('sha256').update(authority).digest())
  return {
    cookie: `${name}=v1.${body}.${signature}`,
    expiresAt,
  }
}

function safeEqual(a, b) {
  const left = Buffer.from(a, 'utf8')
  const right = Buffer.from(b, 'utf8')
  if (left.byteLength !== right.byteLength) return false
  return timingSafeEqual(left, right)
}

// ---------- 服务 ----------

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

function main() {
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

  const secretBase64 = readBrowserSecret()
  const secret = decodeBase64Url(secretBase64)
  if (secret.byteLength !== 32) {
    console.error('凭据里的 secret 长度不是 32 字节，无法签发 cookie')
    process.exit(1)
  }

  // 简单的失败限速，避免暴力猜口令。
  const failures = new Map()

  const server = createServer(async (req, res) => {
    const started = Date.now()
    try {
      const url = new URL(req.url ?? '/', 'http://pair.local')

      if (req.method === 'GET' && url.pathname === '/health') {
        json(res, 200, { ok: true, service: 'dsh-pair' })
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
        const authority = typeof body.authority === 'string' ? body.authority.trim() : ''

        if (!authority || !/^[A-Za-z0-9._:\-\[\]]+$/.test(authority)) {
          json(res, 400, { error: 'authority 不合法' })
          return
        }

        if (!safeEqual(code, args.code)) {
          record.count += 1
          if (record.count >= 5) {
            record.until = Date.now() + 60_000
            record.count = 0
          }
          failures.set(remote, record)
          console.log(`[${new Date().toISOString()}] 口令错误 ${remote}`)
          json(res, 403, { error: '口令不正确' })
          return
        }

        failures.delete(remote)
        const signed = signCookie({ secret, authority, days: args.days })
        console.log(`[${new Date().toISOString()}] 配对成功 ${remote} → ${authority}，${args.days} 天有效`)
        json(res, 200, { cookie: signed.cookie, expiresAt: signed.expiresAt, authority })
        return
      }

      json(res, 404, { error: 'not found' })
    } catch (error) {
      console.error('请求处理失败:', error)
      try { json(res, 500, { error: '服务器内部错误' }) } catch { /* 已发送 */ }
    } finally {
      void started
    }
  })

  server.listen(args.port, args.host, () => {
    const token = randomUUID().slice(0, 8)
    console.log('')
    console.log('  DSH Remote 配对服务已启动')
    console.log('  ─────────────────────────────')
    console.log(`  监听：    http://${args.host}:${args.port}`)
    console.log(`  口令：    ${args.code}`)
    console.log(`  有效期：  ${args.days} 天`)
    console.log(`  实例 ID： ${token}`)
    console.log('')
    console.log('  手机端填“主机地址 / DSH 端口 / 配对端口 3081 / 固定口令”即可。')
    console.log('  按 Ctrl+C 停止。')
    console.log('')
  })

  server.on('error', error => {
    console.error('启动失败：' + error.message)
    process.exit(1)
  })
}

main()
