import { DatabaseSync } from 'node:sqlite';

export async function store(filename, connectionString) {
  let query, close;
  if (connectionString) {
    const { Pool } = await import('pg');
    const pool = new Pool(postgresOptions(connectionString));
    pool.on('error', () => console.error('Account database connection lost'));
    query = postgresQuery(pool);
    close = () => pool.end();
  } else {
    const db = new DatabaseSync(filename);
    db.exec('PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;');
    query = async (sql,...args) => db.prepare(sql).all(...args);
    close = () => db.close();
  }
  try {
    await initialize(query);
    if(connectionString) {
      const columns=await query("SELECT 1 FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='rl_downloads' AND column_name='kind'");
      if(!columns.length) await query("ALTER TABLE rl_downloads ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'zip'");
    } else if(!(await query('PRAGMA table_info(rl_downloads)')).some(row=>row.name==='kind')){
      await query("ALTER TABLE rl_downloads ADD COLUMN kind TEXT NOT NULL DEFAULT 'zip'");
    }
  }
  catch (error) { await close(); throw error; }
  return {query,close};
}

export function postgresOptions(connectionString) {
    const url = new URL(connectionString);
    // Never let URL parameters override certificate verification.
    return { host:url.hostname, port:Number(url.port || 5432),
      database:decodeURIComponent(url.pathname.slice(1)), user:decodeURIComponent(url.username),
      password:decodeURIComponent(url.password), ssl:{rejectUnauthorized:true},
      max:4, connectionTimeoutMillis:10000, statement_timeout:10000 };
}

export async function initialize(query) {
  for (const sql of [
    'CREATE TABLE IF NOT EXISTS rl_accounts (id TEXT PRIMARY KEY, email TEXT UNIQUE NOT NULL, verified BIGINT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS rl_downloads (id TEXT PRIMARY KEY, account TEXT NOT NULL REFERENCES rl_accounts(id) ON DELETE CASCADE, version TEXT NOT NULL, sent BIGINT NOT NULL, kind TEXT NOT NULL DEFAULT \'zip\')',
    'CREATE INDEX IF NOT EXISTS rl_download_account ON rl_downloads(account)',
    'CREATE INDEX IF NOT EXISTS rl_sent ON rl_downloads(sent,account)',
    'CREATE TABLE IF NOT EXISTS rl_activity (account TEXT REFERENCES rl_accounts(id) ON DELETE CASCADE, day TEXT NOT NULL, PRIMARY KEY(account,day))',
    'CREATE INDEX IF NOT EXISTS rl_days ON rl_activity(day)',
    'CREATE TABLE IF NOT EXISTS rl_app_usage (digest TEXT PRIMARY KEY, last_day TEXT NOT NULL, expires BIGINT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS rl_opt_in (digest TEXT PRIMARY KEY, last_day TEXT, expires BIGINT NOT NULL)',
    'CREATE TABLE IF NOT EXISTS rl_clients (token TEXT PRIMARY KEY, account TEXT UNIQUE NOT NULL REFERENCES rl_accounts(id) ON DELETE CASCADE, expires BIGINT NOT NULL)'
  ]) await query(sql);
}

export function postgresQuery(client) {
    return async (sql,...args) => {
      let i=0;
      return (await client.query(sql.replaceAll('?',()=>'$'+(++i)), args)).rows;
    };
}
