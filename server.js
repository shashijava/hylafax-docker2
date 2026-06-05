const express = require('express');
const multer = require('multer');
const { exec } = require('child_process');
const { S3Client, PutObjectCommand, GetObjectCommand } = require('@aws-sdk/client-s3');
const { getSignedUrl } = require('@aws-sdk/s3-request-presigner');
const { Pool } = require('pg');
const path = require('path');
const fs = require('fs');

const app = express();
app.use(express.json());

// --- S3 Setup (supports LocalStack for local dev) ---
const isLocal = process.env.NODE_ENV !== 'production';

const s3 = new S3Client({
  region: process.env.AWS_REGION || 'us-east-1',
  ...(isLocal && {
    endpoint: 'http://localstack:4566',
    forcePathStyle: true,
    credentials: { accessKeyId: 'test', secretAccessKey: 'test' },
  }),
});

const S3_BUCKET = process.env.S3_BUCKET || 'fax-bucket';

// --- PostgreSQL Setup ---
const db = new Pool({
  host:     process.env.DB_HOST,
  port:     process.env.DB_PORT || 5432,
  database: process.env.DB_NAME,
  user:     process.env.DB_USER,
  password: process.env.DB_PASSWORD,
});

// --- Multer (file upload) ---
const upload = multer({ dest: '/tmp/fax-uploads/' });

// -------------------------------------------------------
// DB: Initialize table
// -------------------------------------------------------
async function initDB() {
  await db.query(`
    CREATE TABLE IF NOT EXISTS faxes (
      id           SERIAL PRIMARY KEY,
      job_id       VARCHAR(255),
      to_number    VARCHAR(20)  NOT NULL,
      status       VARCHAR(50)  DEFAULT 'pending',
      s3_key       TEXT,
      file_name    VARCHAR(255),
      pages        INTEGER,
      error_msg    TEXT,
      created_at   TIMESTAMP    DEFAULT NOW(),
      updated_at   TIMESTAMP    DEFAULT NOW()
    )
  `);
  console.log('DB initialized');
}

// -------------------------------------------------------
// S3: Upload PDF
// -------------------------------------------------------
async function uploadToS3(filePath, fileName) {
  const s3Key = `faxes/${Date.now()}-${fileName}`;
  const fileBuffer = fs.readFileSync(filePath);

  await s3.send(new PutObjectCommand({
    Bucket: S3_BUCKET,
    Key: s3Key,
    Body: fileBuffer,
    ContentType: 'application/pdf',
  }));

  return s3Key;
}

// -------------------------------------------------------
// HylaFAX: Send fax via sendfax CLI
// -------------------------------------------------------
async function sendFaxViaHylaFAX(toNumber, filePath) {
  return new Promise((resolve, reject) => {
    const hylafaxHost = process.env.HYLAFAX_HOST || 'hylafax-service';
    const cmd = `sendfax -h ${hylafaxHost} -n -d ${toNumber} ${filePath}`;

    exec(cmd, (error, stdout, stderr) => {
      if (error) {
        reject(new Error(stderr || error.message));
        return;
      }

      // Extract job ID from output e.g. "request id is 42 (group id 42)"
      const match = stdout.match(/request id is (\d+)/);
      const jobId = match ? match[1] : null;
      resolve(jobId);
    });
  });
}

// -------------------------------------------------------
// POST /fax/send  — Send a fax
// -------------------------------------------------------
app.post('/fax/send', upload.single('file'), async (req, res) => {
  const { to_number } = req.body;

  if (!to_number) {
    return res.status(400).json({ error: 'to_number is required' });
  }
  if (!req.file) {
    return res.status(400).json({ error: 'PDF file is required' });
  }

  const filePath = req.file.path;
  const fileName = req.file.originalname;

  try {
    // 1. Upload PDF to S3
    const s3Key = await uploadToS3(filePath, fileName);

    // 2. Insert DB record
    const result = await db.query(`
      INSERT INTO faxes (to_number, status, s3_key, file_name)
      VALUES ($1, 'queued', $2, $3)
      RETURNING id
    `, [to_number, s3Key, fileName]);

    const faxId = result.rows[0].id;

    // 3. Send via HylaFAX
    const jobId = await sendFaxViaHylaFAX(to_number, filePath);

    // 4. Update DB with job ID
    await db.query(`
      UPDATE faxes SET job_id = $1, status = 'sending', updated_at = NOW()
      WHERE id = $2
    `, [jobId, faxId]);

    // 5. Cleanup temp file
    fs.unlinkSync(filePath);

    res.json({
      success: true,
      fax_id: faxId,
      job_id: jobId,
      to_number,
      status: 'sending',
      s3_key: s3Key,
    });

  } catch (err) {
    console.error('Send fax error:', err);

    // Cleanup temp file on error
    if (fs.existsSync(filePath)) fs.unlinkSync(filePath);

    res.status(500).json({ error: err.message });
  }
});

// -------------------------------------------------------
// GET /fax/status/:id  — Get fax status
// -------------------------------------------------------
app.get('/fax/status/:id', async (req, res) => {
  try {
    const result = await db.query(
      'SELECT * FROM faxes WHERE id = $1',
      [req.params.id]
    );

    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Fax not found' });
    }

    res.json(result.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// -------------------------------------------------------
// GET /fax/list  — List all faxes
// -------------------------------------------------------
app.get('/fax/list', async (req, res) => {
  try {
    const { status, limit = 20, offset = 0 } = req.query;

    let query = 'SELECT * FROM faxes';
    const params = [];

    if (status) {
      query += ' WHERE status = $1';
      params.push(status);
    }

    query += ` ORDER BY created_at DESC LIMIT $${params.length + 1} OFFSET $${params.length + 2}`;
    params.push(limit, offset);

    const result = await db.query(query, params);
    res.json({ faxes: result.rows, total: result.rows.length });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// -------------------------------------------------------
// GET /fax/download/:id  — Get signed S3 URL to download fax PDF
// -------------------------------------------------------
app.get('/fax/download/:id', async (req, res) => {
  try {
    const result = await db.query(
      'SELECT s3_key FROM faxes WHERE id = $1',
      [req.params.id]
    );

    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Fax not found' });
    }

    const { s3_key } = result.rows[0];
    const url = await getSignedUrl(s3, new GetObjectCommand({
      Bucket: S3_BUCKET,
      Key: s3_key,
    }), { expiresIn: 3600 }); // 1 hour

    res.json({ download_url: url });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// -------------------------------------------------------
// GET /health
// -------------------------------------------------------
app.get('/health', (req, res) => {
  res.json({ status: 'ok', service: 'fax-api' });
});

// -------------------------------------------------------
// Start server
// -------------------------------------------------------
const PORT = process.env.PORT || 3000;

initDB().then(() => {
  app.listen(PORT, () => {
    console.log(`Fax API running on port ${PORT}`);
  });
}).catch(err => {
  console.error('Failed to initialize DB:', err);
  process.exit(1);
});
