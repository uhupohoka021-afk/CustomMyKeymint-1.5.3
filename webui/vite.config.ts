import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

export default defineConfig({
  base: '',
  plugins: [vue()],
  build: {
    target: 'chrome94',
    cssTarget: 'chrome94',
    // The packaged UI contains additional assets absent from the Vue sources.
    outDir: 'dist',
    emptyOutDir: true,
    cssCodeSplit: false,
  },
})
