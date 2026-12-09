# frozen_string_literal: true

module Finance
  class DocumentsController < ApplicationController
    include BillPayments
    include MeetingExceptions
    include DocumentDecisions
    include DocumentFiles
    include CashHandover
    include ArchiveMoves
    include DocumentValues
    include DocumentFilters

    MONTH = /\A\d{4}-\d{2}\z/

    def index
      months = documents.where.not(competence: nil).distinct.pluck(:competence)
      @month = requested_month || Time.zone.today.strftime('%Y-%m')
      @months = (months | [@month]).compact.sort.reverse
      list_documents
      @paid_bills = paid_bills
      @cash_ledger = cash_ledger
    end

    def edit
      @document = editable.find(params[:id])
    end

    # Edits only reach the database once Drive took the new name and folder.
    def update
      @document = editable.find(params[:id])
      if assign_and_validate && refile
        redirect_to finance_documents_path(month: @document.competence),
                    notice: "Salvo como #{@document.drive_name}"
      else
        render :edit, status: :unprocessable_entity
      end
    end

    private

    def documents
      current_account.finance_documents.where.not(state: 'discarded')
    end

    # Per person: [name, S-24 count, cents] of the cash they still hold.
    # [who, how many S-24s, cents], "who" saying who they owe when someone else made the Pix.
    def cash_ledger
      owed = documents.cash_pending.select(&:cash_owed?)
      owed.group_by { |document| [document.cash_holder_name, document.cash_creditor.to_s] }
        .sort.map { |(holder, creditor), list| ledger_line(holder, creditor, list) }
    end

    def ledger_line(holder, creditor, list)
      [[holder, creditor.presence].compact.join(' deve a '), list.size,
       list.sum { |document| document.amount_cents.to_i }]
    end

    def editable
      documents.where.not(drive_file_id: nil)
    end

    # Any month can be opened, also one with nothing archived yet.
    def requested_month
      params[:month].to_s[MONTH]
    end

    helper_method def checklist
      MonthChecklist.new(account: current_account, month: @month).items
    end

    helper_method def meeting_exceptions
      first = Date.parse("#{@month}-01")
      current_account.finance_meeting_exceptions.where(date: first..first.end_of_month).order(:date)
    end

    helper_method def open_bills
      documents.open_bills.order(:due_date)
    end

    # The bills paid by this month's receipts, by id.
    def paid_bills
      documents.where(id: @documents.filter_map(&:bill_id)).index_by(&:id)
    end

    def refile
      @document.assign_attributes(drive_url: move_in_drive[:web_view_link], value_source: 'human',
                                  drive_filename: nil)
      @document.add_flag(:renamed)
      @document.record_correction(by_telegram_id: nil, by_name: current_user.name, text: 'khtools')
      @document.save!
    rescue GoogleDrive::Client::Error => exception
      flash.now[:alert] = "O Drive recusou a mudança: #{exception.message}"
      false
    end

    def move_in_drive(document = @document, name: Naming.filename(document:))
      folder = MonthFolder.new(account: current_account, drive:)
        .find_or_create(competence: document.competence)
      drive.move(id: document.drive_file_id, name:, parent_id: folder,
                 app_properties: app_properties(document))
    end

    def app_properties(document)
      document.slice(:kind, :competence, :amount_cents).symbolize_keys
        .merge(khtools_id: document.id)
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
