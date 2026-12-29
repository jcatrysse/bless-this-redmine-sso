# frozen_string_literal: true

class SsoProvidersController < ApplicationController
  layout 'admin'
  self.main_menu = false
  menu_item :bless_this_sso

  before_action :require_admin
  before_action :build_provider, only: [:new, :create]
  before_action :find_provider, only: [:edit, :update, :destroy]
  require_sudo_mode :create, :update, :destroy

  def index
    @providers = SsoProvider.sorted.to_a
    @user_counts = SsoIdentity.group(:issuer).count
    @auth_source_names = AuthSource.pluck(:id, :name).to_h
  end

  def new
  end

  def create
    if @provider.save
      flash[:notice] = l(:notice_successful_create)
      redirect_to sso_providers_path
    else
      render action: 'new'
    end
  end

  def edit
  end

  def update
    @provider.safe_attributes = params[:sso_provider]
    if @provider.save
      flash[:notice] = l(:notice_successful_update)
      redirect_to sso_providers_path
    else
      render action: 'edit'
    end
  end

  def destroy
    if @provider.destroy
      flash[:notice] = l(:notice_successful_delete)
    else
      flash[:error] = ERB::Util.h(@provider.errors.full_messages.join(', '))
    end
    redirect_to sso_providers_path
  end

  private

  def build_provider
    @provider = SsoProvider.new
    # Only the first one can take any account.
    @provider.accounts = SsoProvider::OWN if SsoProvider.exists?
    @provider.safe_attributes = params[:sso_provider]
  end

  def find_provider
    @provider = SsoProvider.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_404
  end
end
