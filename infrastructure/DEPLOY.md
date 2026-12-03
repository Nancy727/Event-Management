# Cloud deployment (CloudFormation + bootstrap)

1. Push this repo to GitHub (the EC2 instance clones it).
2. CloudFormation -> stack -> Update -> Replace template -> `infrastructure/cloudformation.yaml`.
3. Wait ~10-15 minutes after the stack finishes: the instance installs Docker, builds the app,
   Jenkins (+Trivy), Prometheus, Node Exporter and Grafana. Log: `sudo tail -f /var/log/sintu-bootstrap.log`.
4. Logins are generated on the server: `sudo cat /root/sintu-credentials.txt`
   (EC2 -> Instance -> Connect -> Session Manager, no SSH needed).

| URL (see stack Outputs) | What |
|---|---|
| http://EIP | Website (public) |
| http://EIP:8080 | Jenkins - job `sintu-decorators-pipeline` |
| http://EIP:3000 | Grafana - "Sintu Decorators" folder |
| http://EIP:9090 | Prometheus (login: admin / PROMETHEUS_ADMIN_PASSWORD) |

## Why stop/start is safe
- **Elastic IP**: the public IP never changes.
- Containers talk by service name; the frontend calls `/api` (relative); Jenkins deploys to the host
  over the Docker bridge gateway `172.17.0.1`, a private address that never changes.
- Docker starts at boot and every container has `restart: unless-stopped`.
- Your own IP changing does not matter: website, Jenkins, Grafana and Prometheus are open to any network
  behind their logins; server access uses Session Manager. `MyIPAddress` only affects SSH.
