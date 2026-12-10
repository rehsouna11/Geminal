#!/bin/zsh
# Builds a throwaway project, prompt and history for the README recordings, so nothing personal is filmed.
set -e
D=${GEMINAL_DEMO_ROOT:-/tmp/geminal-demo}
rm -rf $D && mkdir -p $D/zdotdir $D/acme-web
cat > $D/zdotdir/.zshrc <<'RC'
PROMPT='%F{blue}%1~%f %F{magenta}❯%f '
RPROMPT=
HISTFILE=${0:A:h}/.zsh_history
HISTSIZE=1000 SAVEHIST=1000
unsetopt BEEP
export CLICOLOR=1
RC
print -l "git status" "git pull" "npm run dev" "npm test" "docker compose up -d" "ls -la" > $D/zdotdir/.zsh_history
cd $D/acme-web
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.com
git init -q -b main
mkdir -p src/components public
print '{ "name": "acme-web", "scripts": { "dev": "vite", "build": "vite build", "test": "vitest", "lint": "eslint src" } }' > package.json
print 'export const app = () => "hello"' > src/app.ts
print 'export const Navbar = () => null' > src/components/Navbar.tsx
print '# acme-web' > README.md
git add -A && git commit -qm "Initial commit"
print '.env' > .gitignore && git add -A && git commit -qm "Ignore env files"
print 'export const Login = () => null' > src/components/Login.tsx && git add -A && git commit -qm "Add login form"
print 'body { margin: 0 }' > public/style.css && git add -A && git commit -qm "Add base styles"
print '# acme-web\nA demo app.' > README.md && git add -A && git commit -qm "Write the readme"
git branch feature/login && git branch fix/navbar && git branch release/1.0
echo $D
