#!/bin/bash
# ==================================
# OAN Service Instance Bootstrap Script
# ==================================
# This script runs on every private EC2 instance.

exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1

echo "========================================="
echo "Starting OAN setup for role: ${role}"
echo "========================================="

# ----------------------------------
# 1. Install Docker (all instances)
# ----------------------------------
echo "[1/2] Installing Docker..."
apt-get update -y
apt-get install -y docker.io unzip
systemctl start docker
systemctl enable docker
usermod -aG docker ubuntu

# ----------------------------------
# 2. Role-specific service setup
# ----------------------------------
echo "[2/2] Setting up service for role: ${role}..."

# ==========================================
# ECR-based services
# ==========================================
%{ if ecr_image_uri != "" }
echo "ECR service detected. Installing AWS CLI and pulling image..."
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
./aws/install
rm -rf awscliv2.zip aws/

n=0
until [ "$n" -ge 5 ]; do
  aws ecr get-login-password --region ${ecr_region} | \
    docker login --username AWS --password-stdin ${ecr_registry_url} && break
  n=$((n+1))
  echo "ECR login failed. Retrying in 5 seconds... (attempt $n/5)"
  sleep 5
done

IMAGE_URI="${ecr_image_uri}"
echo "Pulling image: $IMAGE_URI"
docker pull "$IMAGE_URI"

mkdir -p /opt/oan
cat > /opt/oan/.env.raw <<'ENVFILE'
${env_content}
ENVFILE

echo "Injecting Private IPs into configuration..."
%{ for service_role, ip in private_ips ~}
sed -i "s/__${upper(service_role)}_HOST__/${ip}/g" /opt/oan/.env.raw
%{ endfor ~}

grep -v '^\s*#' /opt/oan/.env.raw | grep -v '^\s*$' | grep -v '^==' | grep -v '^---' | sed 's/ *= */=/' > /opt/oan/.env
rm -f /opt/oan/.env.raw

echo "Running container: ${role} on port mapping ${service_port} -> ${container_port}"
# Force removal of existing container with the same name if it exists
docker rm -f ${role} || true

docker run -d \
  --name ${role} \
  --restart unless-stopped \
  --env-file /opt/oan/.env \
  -p ${service_port}:${container_port} \
  "$IMAGE_URI"
%{ endif }

# ==========================================
# Consolidated Database Instance
# Runs: PostgreSQL (5432), Redis (6379),
#        OpenSearch (9200), Marqo (8882)
# ==========================================

%{ if role == "database" }
echo "Setting up consolidated Database instance..."
echo "This instance runs: PostgreSQL, Redis, OpenSearch, Marqo"

# ------------------------------------------
# 1. PostgreSQL (port 5432)
# ------------------------------------------
echo "[DB 1/4] Setting up PostgreSQL..."

# Write the SQL schema and seed data
# NOTE: docker-entrypoint-initdb.d scripts only run on first container start (empty data dir).
# A fallback is added below to handle re-deployments with existing volumes.
cat << 'EOF' > /home/ubuntu/init.sql
-- ============================================
-- ENABLE EXTENSIONS
-- ============================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ============================================
-- DROP TABLES (Reverse Dependency Order)
-- ============================================
DROP TABLE IF EXISTS dead_letter_logs CASCADE;
DROP TABLE IF EXISTS winston_logs CASCADE;
DROP TABLE IF EXISTS errordetails CASCADE;
DROP TABLE IF EXISTS errors CASCADE;
DROP TABLE IF EXISTS event_processors CASCADE;
DROP TABLE IF EXISTS feedback CASCADE;
DROP TABLE IF EXISTS questions CASCADE;
DROP TABLE IF EXISTS leaderboard CASCADE;
DROP TABLE IF EXISTS village_list CASCADE;

-- ============================================
-- TABLE: dead_letter_logs
-- ============================================
CREATE TABLE dead_letter_logs (
    level           VARCHAR(255),
    event_name      VARCHAR(255),
    message         TEXT,
    meta            JSONB,
    "timestamp"     TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    sync_status     INTEGER DEFAULT 0
);

-- ============================================
-- TABLE: winston_logs
-- ============================================
CREATE TABLE winston_logs (
    level           VARCHAR(255),
    message         TEXT,
    meta            JSONB,
    "timestamp"     TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    sync_status     INTEGER DEFAULT 0
);

-- ============================================
-- TABLE: village_list
-- ============================================
CREATE TABLE village_list (
    village_code    BIGINT PRIMARY KEY,
    taluka_code     BIGINT,
    district_code   BIGINT,
    created_at      TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- TABLE: leaderboard
-- ============================================
CREATE TABLE leaderboard (
    unique_id           VARCHAR(255) PRIMARY KEY,
    mobile              VARCHAR(20),
    username            VARCHAR(255),
    email               VARCHAR(255),
    role                VARCHAR(100),
    farmer_id           VARCHAR(100),
    registered_location JSONB,
    record_count        INTEGER,
    village_code        BIGINT,
    taluka_code         BIGINT,
    district_code       BIGINT,
    last_updated        TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- TABLE: errordetails
-- ============================================
CREATE TABLE errordetails (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    unique_id           VARCHAR(255),
    uid                 VARCHAR(255),
    sid                 VARCHAR(255),
    groupdetails        TEXT,
    channel             VARCHAR(100),
    ets                 BIGINT,
    qid                 VARCHAR(255),
    errortext           TEXT,
    mobile              VARCHAR(20),
    username            VARCHAR(255),
    email               VARCHAR(255),
    role                VARCHAR(100),
    farmer_id           VARCHAR(100),
    registered_location JSONB,
    device_location     JSONB,
    agristack_location  JSONB,
    created_at          TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- TABLE: errors
-- ============================================
CREATE TABLE errors (
    id              UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    uid             TEXT,
    sid             TEXT,
    errortype       TEXT,
    errormessage    TEXT,
    errorstack      TEXT,
    created_at      TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    ets             BIGINT,
    channel         TEXT
);

-- ============================================
-- TABLE: questions
-- ============================================
CREATE TABLE questions (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    unique_id           VARCHAR(255),
    uid                 VARCHAR(255),
    sid                 VARCHAR(255),
    groupdetails        TEXT,
    channel             VARCHAR(100),
    ets                 BIGINT,
    questiontext        TEXT,
    questionsource      VARCHAR(255),
    answertext          TEXT,
    answer              TEXT,
    mobile              VARCHAR(20),
    username            VARCHAR(255),
    email               VARCHAR(255),
    role                VARCHAR(100),
    farmer_id           VARCHAR(100),
    registered_location JSONB,
    device_location     JSONB,
    agristack_location  JSONB,
    created_at          TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_new              BOOLEAN DEFAULT FALSE
);

-- ============================================
-- TABLE: feedback
-- ============================================
CREATE TABLE feedback (
    id                  UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    unique_id           VARCHAR(255),
    uid                 VARCHAR(255),
    sid                 VARCHAR(255),
    groupdetails        JSONB,
    channel             VARCHAR(100),
    ets                 BIGINT,
    feedbacktext        TEXT,
    questiontext        TEXT,
    answertext          TEXT,
    qid                 VARCHAR(255),
    feedbacktype        VARCHAR(50),
    mobile              VARCHAR(20),
    username            VARCHAR(255),
    email               VARCHAR(255),
    role                VARCHAR(100),
    farmer_id           VARCHAR(100),
    registered_location JSONB,
    device_location     JSONB,
    agristack_location  JSONB,
    created_at          TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- TABLE: event_processors
-- ============================================
CREATE TABLE event_processors (
    id                  SERIAL PRIMARY KEY,
    event_type          VARCHAR(255) NOT NULL,
    table_name          VARCHAR(255) UNIQUE NOT NULL,
    field_verification  VARCHAR(500) NOT NULL,
    field_mappings      JSONB NOT NULL,
    is_active           BOOLEAN DEFAULT TRUE,
    created_at          TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at          TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- INDEXES
-- ============================================
CREATE INDEX idx_errordetails_uid ON errordetails(uid);
CREATE INDEX idx_errordetails_sid ON errordetails(sid);
CREATE INDEX idx_errordetails_created_at ON errordetails(created_at);
CREATE INDEX idx_errordetails_channel ON errordetails(channel);
CREATE INDEX idx_errors_uid ON errors(uid);
CREATE INDEX idx_errors_created_at ON errors(created_at);
CREATE INDEX idx_errors_errortype ON errors(errortype);
CREATE INDEX idx_questions_uid ON questions(uid);
CREATE INDEX idx_questions_sid ON questions(sid);
CREATE INDEX idx_questions_created_at ON questions(created_at);
CREATE INDEX idx_questions_is_new ON questions(is_new);
CREATE INDEX idx_questions_channel ON questions(channel);
CREATE INDEX idx_feedback_uid ON feedback(uid);
CREATE INDEX idx_feedback_qid ON feedback(qid);
CREATE INDEX idx_feedback_created_at ON feedback(created_at);
CREATE INDEX idx_feedback_feedbacktype ON feedback(feedbacktype);
CREATE INDEX idx_leaderboard_farmer_id ON leaderboard(farmer_id);
CREATE INDEX idx_leaderboard_village_code ON leaderboard(village_code);
CREATE INDEX idx_leaderboard_record_count ON leaderboard(record_count);

-- ============================================
-- SEED DATA
-- ============================================
INSERT INTO village_list (village_code, taluka_code, district_code) VALUES (101001, 101, 10);
INSERT INTO village_list (village_code, taluka_code, district_code) VALUES (101002, 101, 10);
INSERT INTO leaderboard (unique_id, mobile, username, email, role, farmer_id, registered_location, record_count, village_code, taluka_code, district_code) VALUES ('user_001', '9876500000', 'Ramesh', 'ramesh@example.com', 'farmer', 'F001', '{"state": "TG", "taluka": "T1", "village": "V1", "district": "D1"}', 5, 101001, 101, 10);
INSERT INTO errordetails (unique_id, uid, sid, groupdetails, channel, ets, qid, errortext, mobile, username, email, role, farmer_id, registered_location, device_location, agristack_location) VALUES ('err_001', 'u001', 's001', '{"group": "G1"}', 'mobile', 1706600000000, 'Q001', 'Sample error text', '9000000000', 'Ramesh', 'ramesh@example.com', 'farmer', 'F001', '{"code": 101001}', '{"lat": 17.0, "lon": 78.0}', '{"agri": "loc"}');
INSERT INTO errors (uid, sid, errortype, errormessage, errorstack, ets, channel) VALUES ('u001', 's001', 'NETWORK_ERROR', 'Network failed', 'stack here', 1706600000100, 'web');
INSERT INTO questions (unique_id, uid, sid, groupdetails, channel, ets, questiontext, questionsource, answertext, answer, mobile, username, email, role, farmer_id, registered_location, device_location, agristack_location, is_new) VALUES ('q001', 'u001', 's001', '{"grp": "G"}', 'mobile', 1706601000000, 'What is crop rotation?', 'User', 'Crop rotation improves soil', 'Yes', '9876500001', 'Suresh', 'suresh@example.com', 'farmer', 'F002', '{"vc": 101002}', '{"lat": 17.1, "lon": 78.1}', '{"agri": "loc"}', true);
INSERT INTO feedback (unique_id, uid, sid, groupdetails, channel, ets, feedbacktext, questiontext, answertext, qid, feedbacktype) VALUES ('fb001', 'u001', 's001', '{"grp": "X"}', 'telegram', 1706602000000, 'Good answer', 'What is drip irrigation?', 'Drip irrigation saves water', 'q001', 'like');
INSERT INTO event_processors (event_type, table_name, field_verification, field_mappings, is_active) VALUES ('TEST_EVENT', 'questions', 'edata.test.path', '{"field1": "value1", "field2": "value2"}', true);
EOF

echo "Starting PostgreSQL container on port 5432..."
docker run -d \
  --name telemetry-postgres \
  --restart unless-stopped \
  -e POSTGRES_USER=${postgres_user} \
  -e POSTGRES_PASSWORD=${postgres_password} \
  -e POSTGRES_DB=${postgres_db} \
  -p 5432:5432 \
  -v pgdata:/var/lib/postgresql/data \
  -v /home/ubuntu/init.sql:/docker-entrypoint-initdb.d/init.sql \
  postgres:14

# Fallback: If volume already existed, docker-entrypoint-initdb.d is skipped.
# Wait for PostgreSQL to be ready, then apply init.sql manually if tables are missing.
echo "Waiting for PostgreSQL to be ready..."
for i in $(seq 1 30); do
  docker exec telemetry-postgres pg_isready -U ${postgres_user} -d ${postgres_db} && break
  echo "  Waiting... ($i/30)"
  sleep 2
done

# Check if the 'questions' table exists (as a canary for whether init ran)
TABLE_EXISTS=$(docker exec telemetry-postgres psql -U ${postgres_user} -d ${postgres_db} -tAc "SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='questions');")
if [ "$TABLE_EXISTS" != "t" ]; then
  echo "Tables not found — running init.sql manually..."
  docker exec -i telemetry-postgres psql -U ${postgres_user} -d ${postgres_db} < /home/ubuntu/init.sql
  echo "init.sql applied successfully."
else
  echo "Tables already exist — skipping init.sql."
fi

# ------------------------------------------
# 2. Redis (port 6379)
# ------------------------------------------
echo "[DB 2/4] Setting up Redis on port 6379..."
docker run -d \
  --name redis \
  --restart unless-stopped \
  -p 6379:6379 \
  -v redisdata:/data \
  redis:latest \
  redis-server --appendonly yes

# ------------------------------------------
# 3. OpenSearch (port 9200)
# ------------------------------------------
echo "[DB 3/4] Setting up OpenSearch on port 9200..."
sysctl -w vm.max_map_count=262144
echo "vm.max_map_count=262144" >> /etc/sysctl.conf
docker run -d \
  --name opensearch \
  --restart unless-stopped \
  -p 9200:9200 -p 9600:9600 \
  -e "discovery.type=single-node" \
  -e "OPENSEARCH_INITIAL_ADMIN_PASSWORD=${opensearch_initial_admin_password}" \
  -v osdata:/usr/share/opensearch/data \
  opensearchproject/opensearch:latest

# ------------------------------------------
# 4. Marqo (port 8882)
# ------------------------------------------
echo "[DB 4/4] Marqo placeholder (port 8882)..."
echo "Marqo placeholder"

echo "All database containers started on this instance."
%{ endif }

%{ if role == "Key-cloak" }
echo "Setting up Keycloak via Docker..."

# Write realm config from Terraform env_content (keycloak-realm.json)
mkdir -p /opt/keycloak
cat > /opt/keycloak/keycloak-realm.json <<'REALMJSON'
${env_content}
REALMJSON

docker run -d \
  --name keycloak \
  --restart unless-stopped \
  -p ${service_port}:${container_port} \
  -e KC_BOOTSTRAP_ADMIN_USERNAME=${keycloak_admin} \
  -e KC_BOOTSTRAP_ADMIN_PASSWORD=${keycloak_admin_password} \
  -v /opt/keycloak/keycloak-realm.json:/opt/keycloak/data/import/realm.json \
  quay.io/keycloak/keycloak:26.5.3 \
  start-dev --import-realm
%{ endif }

%{ if role == "nominatim" }
echo "Setting up Nominatim via Docker..."
echo "Nominatim placeholder"
%{ endif }

echo "========================================="
echo "OAN setup complete for role: ${role}"
echo "========================================="
