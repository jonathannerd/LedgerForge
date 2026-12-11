import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

export default defineConfig({
  plugins: [react()],
  base: process.env.VITE_LEDGERFORGE_DEMO === '1' ? './' : '/',
  server: { proxy: { '/api': process.env.LEDGERFORGE_API ?? 'http://127.0.0.1:8080' } },
})
