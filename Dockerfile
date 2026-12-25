# syntax=docker/dockerfile:1
# One image for everything: api, worker and migrate run it with different commands (see docker-compose.yml).
# The production Dockerfile has the same shape, but its first stage also compiles a TypeScript monorepo.

FROM node:22-bookworm-slim AS deps
WORKDIR /app
COPY demo-app/package.json demo-app/package-lock.json ./
RUN npm ci --omit=dev

FROM node:22-bookworm-slim AS runtime
ENV NODE_ENV=production \
    MIGRATIONS_DIR=/app/migrations \
    PORT=3000
WORKDIR /app
COPY --from=deps /app/node_modules node_modules
COPY demo-app/ ./
USER node
EXPOSE 3000
CMD ["node", "api.js"]
