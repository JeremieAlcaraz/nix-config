import { S3Client, GetObjectCommand, PutObjectCommand } from '@aws-sdk/client-s3'
import { getSignedUrl } from '@aws-sdk/s3-request-presigner'
import { Hono } from 'hono'

const requiredEnv = [
  'S3_ENDPOINT',
  'S3_REGION',
  'S3_BUCKET',
  'S3_ACCESS_KEY_ID',
  'S3_SECRET_ACCESS_KEY',
  'RESOLVER_BEARER_TOKEN',
]

for (const key of requiredEnv) {
  if (!process.env[key] || process.env[key]!.trim().length === 0) {
    throw new Error(`Missing required env: ${key}`)
  }
}

const port = Number(process.env.PORT ?? '8787')
const bearerToken = process.env.RESOLVER_BEARER_TOKEN!.trim()
const s3Bucket = process.env.S3_BUCKET!.trim()
const s3KeyPrefix = trimSlashes(process.env.S3_KEY_PREFIX ?? 'fit-android/debug')
const minExpires = Number(process.env.MIN_EXPIRES_SECONDS ?? '60')
const maxExpires = Number(process.env.MAX_EXPIRES_SECONDS ?? '900')
const defaultExpires = Number(process.env.DEFAULT_EXPIRES_SECONDS ?? '300')

const s3 = new S3Client({
  region: process.env.S3_REGION,
  endpoint: process.env.S3_ENDPOINT,
  credentials: {
    accessKeyId: process.env.S3_ACCESS_KEY_ID!,
    secretAccessKey: process.env.S3_SECRET_ACCESS_KEY!,
  },
  forcePathStyle: parseBoolean(process.env.S3_FORCE_PATH_STYLE, true),
  requestChecksumCalculation: 'WHEN_REQUIRED',
  responseChecksumValidation: 'WHEN_REQUIRED',
})

const app = new Hono()

app.get('/health', (c) => c.json({ ok: true }))

app.get('/signed-url', async (c) => {
  try {
    enforceBearer(c.req.header('authorization'))

    const objectKey = (c.req.query('objectKey') ?? '').trim()
    const operation = (c.req.query('operation') ?? 'get').trim().toLowerCase()
    const expires = clampExpires(c.req.query('expiresIn'))

    if (!isAllowedOperation(operation)) {
      return c.json({ error: 'Invalid operation. Allowed: get|put' }, 400)
    }

    if (!isValidObjectKey(objectKey)) {
      return c.json({ error: 'Invalid objectKey format' }, 400)
    }

    const fullKey = `${s3KeyPrefix}/${objectKey}`

    const command =
      operation === 'put'
        ? new PutObjectCommand({ Bucket: s3Bucket, Key: fullKey })
        : new GetObjectCommand({ Bucket: s3Bucket, Key: fullKey })

    const url = await getSignedUrl(s3, command, { expiresIn: expires })

    return c.json({
      url,
      expiresIn: expires,
      operation,
    })
  } catch (error: unknown) {
    const message = error instanceof Error ? error.message : 'unknown error'
    if (message === 'Unauthorized') {
      return c.json({ error: 'Unauthorized' }, 401)
    }
    console.error(`[resolver] request failed: ${message}`)
    return c.json({ error: 'Resolver error' }, 500)
  }
})

app.notFound((c) => c.json({ error: 'Not found' }, 404))

Bun.serve({
  fetch: app.fetch,
  port,
})

console.log(`[resolver] started on :${port} bucket=${s3Bucket} prefix=${s3KeyPrefix}`)

function isAllowedOperation(operation: string): boolean {
  return operation === 'get' || operation === 'put'
}

function isValidObjectKey(objectKey: string): boolean {
  if (!objectKey.startsWith('images/')) return false
  if (objectKey.includes('..')) return false
  if (objectKey.startsWith('/')) return false
  return /^images\/[a-f0-9]{64}\.[a-z0-9]{2,10}$/.test(objectKey)
}

function clampExpires(input: string | undefined): number {
  const parsed = Number(input ?? defaultExpires)
  if (!Number.isFinite(parsed)) return defaultExpires
  return Math.min(maxExpires, Math.max(minExpires, Math.round(parsed)))
}

function enforceBearer(authHeader: string | undefined): void {
  if (!authHeader) throw new Error('Unauthorized')
  const [scheme, token] = authHeader.split(' ', 2)
  if ((scheme ?? '').toLowerCase() !== 'bearer') throw new Error('Unauthorized')
  if ((token ?? '').trim() !== bearerToken) throw new Error('Unauthorized')
}

function parseBoolean(value: string | undefined, fallback: boolean): boolean {
  if (!value) return fallback
  const normalized = value.trim().toLowerCase()
  if (['1', 'true', 'yes', 'on'].includes(normalized)) return true
  if (['0', 'false', 'no', 'off'].includes(normalized)) return false
  return fallback
}

function trimSlashes(input: string): string {
  return input.replace(/^\/+|\/+$/g, '')
}
