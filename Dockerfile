# Веб-застосунок «Автосалон» (Node.js + Express + Prisma ORM)
FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends openssl && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY prisma ./prisma
RUN npx prisma generate
COPY . .
ENV NODE_ENV=production PORT=3000
EXPOSE 3000
CMD ["node", "index.js"]
