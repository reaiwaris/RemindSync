/// <reference types="vitest/config" />
import { createRequire } from 'node:module';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

// libsodium-wrappers-sumo ships a broken ESM entry (it imports a file it does not
// publish) and forbids subpath imports, so resolve the CommonJS build explicitly.
const require = createRequire(import.meta.url);
const sodiumCjs = require.resolve('libsodium-wrappers-sumo');

// The app is served by server/relay.mjs (static dist + /dav relay).
// In dev, Vite serves the app and proxies /dav to the relay so the same
// code path is exercised in both modes.
export default defineConfig({
  base: './',
  plugins: [
    react(),
    {
      name: 'remindsync-mobile-csp',
      /**
       * The web/desktop build talks only to its own origin (the local relay
       * forwards WebDAV and AI traffic). The Android build has no relay: requests
       * go straight to the user's WebDAV host and AI endpoint through Capacitor's
       * native HTTP, so the policy has to allow those origins.
       */
      transformIndexHtml(html) {
        if (process.env.RS_TARGET !== 'mobile') return html;
        return html.replace(
          "connect-src 'self'",
          "connect-src 'self' https: http://localhost:* capacitor://localhost",
        );
      },
    },
  ],
  resolve: {
    alias: [{ find: /^libsodium-wrappers-sumo$/, replacement: sodiumCjs }],
  },
  optimizeDeps: {
    include: ['libsodium-wrappers-sumo'],
  },
  server: {
    port: 5273,
    proxy: {
      '/dav': {
        target: 'http://127.0.0.1:8787',
        changeOrigin: false,
      },
    },
  },
  build: {
    // The mobile build needs a relaxed CSP, so it must not overwrite the web /
    // desktop bundle: two outputs, one source tree.
    outDir: process.env.RS_TARGET === 'mobile' ? 'dist-mobile' : 'dist',
    target: 'es2022',
    chunkSizeWarningLimit: 900,
    rollupOptions: {
      output: {
        // Keep the heavy, rarely-changing pieces in their own chunks: the chart
        // library is only fetched when the dashboard opens, and libsodium stays
        // cached across releases.
        manualChunks: {
          react: ['react', 'react-dom'],
          echarts: ['echarts/core', 'echarts/charts', 'echarts/components', 'echarts/renderers'],
          sodium: ['libsodium-wrappers-sumo'],
        },
      },
    },
  },
  test: {
    environment: 'jsdom',
    include: ['tests/**/*.test.{ts,tsx}'],
    setupFiles: ['tests/setup.ts'],
    globals: true,
    testTimeout: 60000,
  },
});
