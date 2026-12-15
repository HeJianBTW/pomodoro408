FROM node:22-alpine
RUN apk add --no-cache chromium font-noto-cjk
WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund
ENV CHROME_PATH=/usr/bin/chromium HOME=/tmp LAYOUT_BIND=0.0.0.0
USER node
COPY server.js inspect.js ./
HEALTHCHECK --interval=10s --timeout=3s --retries=3 CMD wget -qO- http://127.0.0.1:8090/health || exit 1
CMD ["node","server.js"]
