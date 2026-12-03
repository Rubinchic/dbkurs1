// Єдиний екземпляр Prisma Client (ORM) для всього застосунку
const { PrismaClient, Prisma } = require('@prisma/client');

const prisma = new PrismaClient({
  log: process.env.PRISMA_LOG ? ['query', 'warn', 'error'] : ['warn', 'error'],
});

module.exports = { prisma, Prisma };
