import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { ValidationPipe } from '@nestjs/common';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import * as express from 'express';
import { join } from 'path';
import * as fs from 'fs';
import * as zlib from 'zlib';

async function bootstrap() {
  const app = await NestFactory.create(AppModule);

  app.enableCors();

  // Lightweight built-in gzip compression for large JSON/text payloads (no extra dependency)
  app.use((req: express.Request, res: express.Response, next: express.NextFunction) => {
    const accept = String(req.headers['accept-encoding'] || '');
    if (!accept.includes('gzip') || req.path.startsWith('/api/uploads')) {
      return next();
    }
    const origJson = res.json.bind(res);
    res.json = ((body: unknown) => {
      const payload = Buffer.from(JSON.stringify(body));
      if (payload.length < 1024) {
        return origJson(body);
      }
      zlib.gzip(payload, (err, compressed) => {
        if (err || res.headersSent) {
          return origJson(body);
        }
        res.setHeader('Content-Encoding', 'gzip');
        res.setHeader('Vary', 'Accept-Encoding');
        res.setHeader('Content-Type', 'application/json; charset=utf-8');
        res.setHeader('Content-Length', String(compressed.length));
        res.send(compressed);
      });
      return res;
    }) as typeof res.json;
    next();
  });

  // Short browser/CDN cache for public configurator bootstrap
  app.use('/api/vehicles/configurator-bootstrap', (_req: express.Request, res: express.Response, next: express.NextFunction) => {
    res.setHeader('Cache-Control', 'public, max-age=60, stale-while-revalidate=300');
    next();
  });

  const uploadDir = join(process.cwd(), 'uploads');
  if (!fs.existsSync(uploadDir)) {
    fs.mkdirSync(uploadDir, { recursive: true });
  }
  app.use('/api/uploads', express.static(uploadDir, { maxAge: '7d', etag: true }));

  app.setGlobalPrefix('api');
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      transform: true,
      forbidNonWhitelisted: true,
    }),
  );

  const config = new DocumentBuilder()
    .setTitle('Yash Honda CRM API')
    .setDescription('Multi-branch dealership Enquiry & CRM platform')
    .setVersion('1.0')
    .addBearerAuth()
    .build();
  const document = SwaggerModule.createDocument(app, config);
  SwaggerModule.setup('api/docs', app, document);

  const port = process.env.PORT || 3000;
  await app.listen(port, '0.0.0.0');
  console.log(`Yash Honda Backend running on: http://0.0.0.0:${port}/api`);
}
bootstrap();

