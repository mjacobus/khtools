# frozen_string_literal: true

module Finance
  # Checks a month's documents against the statements filed for it (kind "statement"), read
  # from Drive or, before archiving, the local copy. Only the opening balance is stored.
  class ReconciliationsController < ApplicationController
    include DocumentFiles

    MONTH = /\A\d{4}-\d{2}\z/

    def show
      @month = month
      @opening_cents = balance.opening_cents
      @statements = statements.to_a
      @unreadable = {}
      @reconciliation = reconciliation
    end

    def create
      @month = month
      save_opening
      redirect_to finance_reconciliation_path(month: @month)
    end

    private

    def month
      value = params[:month].to_s[MONTH]
      if value && (1..12).cover?(value[5, 2].to_i)
        value
      else
        Competence.month(Date.current.prev_month)
      end
    end

    def balance
      @balance ||= current_account.finance_balances.find_or_initialize_by(competence: @month)
    end

    # ponytail: no negative opening balance; Money.parse reads none.
    def save_opening
      cents = Money.parse(text: params[:opening])
      if cents
        balance.update!(opening_cents: cents)
      else
        flash[:error] = "Saldo inicial \"#{params[:opening]}\" inválido. Use 1.234,56."
      end
    end

    def statements
      current_account.finance_documents.where(kind: 'statement', competence: @month)
        .where.not(state: %w[discarded failed]).order(:id)
    end

    def reconciliation
      texts = @statements.filter_map { |document| readable_text(document) }
      if texts.any?
        Reconciliation.new(account: current_account, month: @month,
                           holder: Statement.new.holder(texts.first),
                           lines: texts.flat_map { |text| Statement.new.parse(text) }.uniq(&:key),
                           opening_cents: @opening_cents)
      end
    end

    # A statement that can't be opened, or has no line in the layout we read, is named on the
    # page; the others are still checked.
    def readable_text(document)
      text = text(document)
      if Statement.new.parse(text).empty?
        @unreadable[document.id] = 'nenhum lançamento reconhecido (layout antigo?)'
        nil
      else
        text
      end
    rescue Pdf::Error, GoogleDrive::Client::Error, Telegram::Client::Error => exception
      @unreadable[document.id] = exception.message
      nil
    end

    def text(document)
      Tempfile.create(['statement', '.pdf'], binmode: true) do |file|
        file.write(bytes(document))
        file.flush
        pdf_text(file.path)
      end
    end

    def bytes(document)
      if document.drive_file_id
        drive.download(id: document.drive_file_id)
      else
        File.binread(local_file(document))
      end
    end

    def pdf_text(path)
      Pdf.text(path:)
    rescue Pdf::PasswordError
      Pdf.text(path:, password: current_account.finance_statement_password)
    end

    def drive
      @drive ||= GoogleDrive::Client.new(
        refresh_token: current_account.finance_google_refresh_token,
        client_id: Rails.application.credentials.dig(:oauth, :google, :key),
        client_secret: Rails.application.credentials.dig(:oauth, :google, :secret)
      )
    end
  end
end
