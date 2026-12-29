Rails.application.routes.draw do
  get '/oauth/sso/authorize', to: 'oauth#authorize'
  get '/oauth/callback', to: 'oauth#callback'
  post '/oauth/discover', to: 'oauth#discover'
  post '/oauth/sudo', to: 'oauth#sudo'
  resources :sso_providers, except: :show
end
