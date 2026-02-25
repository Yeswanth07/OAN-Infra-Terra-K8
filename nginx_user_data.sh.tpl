#!/bin/bash
exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1

echo "========================================="
echo "Starting Nginx Proxy Setup"
echo "========================================="

# 1. Install Nginx
echo "Installing Nginx..."
sudo apt-get update -y
sudo apt-get install -y nginx

# 2. Configure Nginx Proxy
# Routes traffic to EKS NodePort services + EC2-based Keycloak
echo "Configuring Nginx..."

cat > /etc/nginx/sites-available/default <<EOF
server {
    listen 80;
    server_name _;

    # Health Check
    location /health {
        return 200 "OK\n";
        add_header Content-Type text/plain;
    }

    # Frontend (Root) → EKS NodePort
    location / {
        proxy_pass http://${eks_node_ip}:${frontend_nodeport};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    # LLM Service → EKS NodePort
    location /api/llm/ {
        rewrite ^/api/llm/(.*)\$ /\$1 break;
        proxy_pass http://${eks_node_ip}:${llm_nodeport};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        # SSE specific
        proxy_read_timeout 300;
        proxy_send_timeout 300;
        
        # Disable buffering for streaming
        proxy_buffering off;
        proxy_cache off;
        # For EventStream
        proxy_set_header Connection keep-alive;
    }

    # Mock Service → EKS NodePort
    location /api/mock/ {
        proxy_pass http://${eks_node_ip}:${mock_nodeport};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    # Telemetry Service → EKS NodePort
    location /api/telemetry/ {
        rewrite ^/api/telemetry/(.*)\$ /\$1 break;
        proxy_pass http://${eks_node_ip}:${telemetry_service_nodeport};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    # Telemetry Dashboard → EKS NodePort
    location /telemetry/ {
        proxy_pass http://${eks_node_ip}:${telemetry_dashboard_nodeport};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    # Telemetry Dashboard via /chat/telemetry/
    location /chat/telemetry/ {
        rewrite ^/chat/telemetry/(.*)\$ /\$1 break;
        proxy_pass http://${eks_node_ip}:${telemetry_dashboard_nodeport};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    # Keycloak Auth → EC2 instance (not on EKS)
    location /auth {
        proxy_pass http://${keycloak_ip}:${keycloak_port};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF

# 3. Reload Nginx
echo "Reloading Nginx..."
sudo systemctl restart nginx
sudo systemctl enable nginx

echo "========================================="
echo "Nginx Proxy Setup Complete"
echo "EKS Node:  ${eks_node_ip}"
echo "Frontend:  NodePort ${frontend_nodeport}"
echo "LLM:       NodePort ${llm_nodeport}"
echo "Mock:      NodePort ${mock_nodeport}"
echo "Keycloak:  ${keycloak_ip}:${keycloak_port} (EC2)"
echo "========================================="
