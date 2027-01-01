FROM node:24-bookworm-slim
WORKDIR /app/portal
COPY portal/package.json portal/package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts
COPY portal/server.mjs portal/kits.mjs portal/summary.mjs portal/public-update.mjs portal/updates.mjs portal/brevo.mjs portal/store.mjs ./
COPY website/ /app/website/
ENV NODE_ENV=production PORT=8082 PORTAL_ZIP=/run/remotelink/setup.zip
USER node
EXPOSE 8082
CMD ["node","server.mjs"]
