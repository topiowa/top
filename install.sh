#!/bin/bash
# ============================================================
# POC Dashboard — Install Script
# Ubuntu 22.04 LTS | รันด้วย: sudo bash install.sh
# ============================================================
set -e

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()    { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
success() { echo -e "${GREEN}[OK]${NC} $1"; }

APP_DIR="/opt/poc_dashboard"
APP_USER="poc_app"
PYTHON="python3"

info "=== POC Dashboard Installer ==="
info "เริ่มติดตั้ง... ใช้เวลาประมาณ 5-10 นาที"

# 1. Update & install deps
info "ติดตั้ง system packages..."
apt-get update -qq
apt-get install -y -qq \
    python3 python3-pip python3-venv \
    postgresql postgresql-contrib \
    nginx \
    curl git unzip \
    certbot python3-certbot-nginx

# 2. Create system user
info "สร้าง system user..."
if ! id "$APP_USER" &>/dev/null; then
    useradd --system --shell /bin/bash --home "$APP_DIR" "$APP_USER"
fi

# 3. Create app directory
info "เตรียม directory..."
mkdir -p "$APP_DIR"
cp -r . "$APP_DIR/"
chown -R "$APP_USER:$APP_USER" "$APP_DIR"

# 4. Python virtual environment
info "ติดตั้ง Python dependencies..."
sudo -u "$APP_USER" $PYTHON -m venv "$APP_DIR/venv"
sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install -q --upgrade pip
sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install -q \
    fastapi uvicorn[standard] \
    psycopg2-binary sqlalchemy \
    python-dotenv \
    apscheduler \
    httpx \
    jinja2 \
    python-multipart \
    passlib[bcrypt] python-jose[cryptography]

# 5. PostgreSQL setup
info "ตั้งค่า PostgreSQL..."
DB_PASS=$(openssl rand -base64 20 | tr -dc 'a-zA-Z0-9' | head -c 20)
sudo -u postgres psql -c "CREATE USER poc_user WITH PASSWORD '$DB_PASS';" 2>/dev/null || \
    sudo -u postgres psql -c "ALTER USER poc_user WITH PASSWORD '$DB_PASS';"
sudo -u postgres psql -c "CREATE DATABASE poc_dashboard OWNER poc_user;" 2>/dev/null || true

# 6. Write .env file
info "สร้าง .env config..."
cat > "$APP_DIR/backend/.env" <<EOF
# Database
DATABASE_URL=postgresql://poc_user:${DB_PASS}@localhost:5432/poc_dashboard

# Odoo Connection (แก้ให้ถูกต้อง)
ODOO_URL=https://your-odoo.example.com
ODOO_DB=your_odoo_database
ODOO_USER=api@yourcompany.com
ODOO_API_KEY=your_odoo_api_key

# Zimbra SMTP (แก้ให้ถูกต้อง)
SMTP_HOST=mail.yourcompany.com
SMTP_PORT=587
SMTP_USER=noreply@yourcompany.com
SMTP_PASSWORD=your_email_password
SMTP_FROM=POC Dashboard <noreply@yourcompany.com>

# App Security
SECRET_KEY=$(openssl rand -hex 32)
EOF
chown "$APP_USER:$APP_USER" "$APP_DIR/backend/.env"
chmod 600 "$APP_DIR/backend/.env"

# 7. Systemd service
info "สร้าง systemd service..."
cat > /etc/systemd/system/poc_dashboard.service <<EOF
[Unit]
Description=POC Dashboard Backend
After=network.target postgresql.service

[Service]
Type=simple
User=$APP_USER
WorkingDirectory=$APP_DIR/backend
EnvironmentFile=$APP_DIR/backend/.env
ExecStart=$APP_DIR/venv/bin/uvicorn main:app --host 127.0.0.1 --port 8000
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable poc_dashboard

# 8. Nginx config
info "ตั้งค่า Nginx..."
cat > /etc/nginx/sites-available/poc_dashboard <<'EOF'
server {
    listen 80;
    server_name _;  # แก้เป็น domain จริง เช่น poc.yourcompany.com

    location /api/ {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location / {
        root /opt/poc_dashboard/frontend;
        index index.html;
        try_files $uri $uri/ /index.html;
    }
}
EOF
ln -sf /etc/nginx/sites-available/poc_dashboard /etc/nginx/sites-enabled/
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl reload nginx

success "=== ติดตั้งเสร็จแล้ว! ==="
echo ""
echo "=============================="
echo " ขั้นตอนถัดไป (สำคัญมาก):"
echo "=============================="
echo "1. แก้ไขไฟล์: sudo nano $APP_DIR/backend/.env"
echo "   - ใส่ ODOO_URL, ODOO_DB, ODOO_USER, ODOO_API_KEY"
echo "   - ใส่ SMTP_HOST, SMTP_USER, SMTP_PASSWORD (Zimbra)"
echo ""
echo "2. รัน database migration:"
echo "   sudo -u $APP_USER $APP_DIR/venv/bin/python $APP_DIR/backend/init_db.py"
echo ""
echo "3. Start service:"
echo "   sudo systemctl start poc_dashboard"
echo "   sudo systemctl status poc_dashboard"
echo ""
echo "4. (Optional) ใส่ SSL certificate:"
echo "   sudo certbot --nginx -d poc.yourcompany.com"
echo ""
echo " DB Password (เก็บไว้): $DB_PASS"
