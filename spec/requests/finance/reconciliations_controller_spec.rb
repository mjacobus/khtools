# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Finance::ReconciliationsController do
  let(:statement) { Rails.root.join('spec/fixtures/finance/statement.txt').read }
  let(:drive) { instance_double(GoogleDrive::Client, download: '%PDF') }

  before do
    grant_access(current_user)
    current_user.save!
    allow(Finance::Pdf).to receive(:text).and_return(statement)
    allow(GoogleDrive::Client).to receive(:new).and_return(drive)
  end

  def statement_document(competence: '2026-10', drive_file_id: 'f1', drive_filename: nil)
    factories.finance_documents.create(account: current_account, state: 'archived',
                                       kind: 'statement', competence:, drive_file_id:,
                                       drive_filename:, drive_url: 'https://drive/statement')
  end

  def document(kind, date, cents)
    factories.finance_documents.create(account: current_account, state: 'archived', kind:,
                                       document_date: date, amount_cents: cents,
                                       competence: date.strftime('%Y-%m'),
                                       drive_url: "https://drive/#{kind}")
  end

  def page = Nokogiri::HTML(response.body)

  def fail_to_open(bytes)
    allow(Finance::Pdf).to receive(:text) do |path:, **|
      if File.binread(path) == bytes
        raise Finance::Pdf::PasswordError, 'Incorrect password'
      end

      statement
    end
  end

  it 'says how to mark a statement when the month has none' do
    statement_document(competence: '2026-09')

    get '/finance/reconciliation', params: { month: '2026-10' }

    expect(page.at('#statements').text).to include('marque como Extrato')
    expect(page.at('input[name=opening]')).to be_present
    expect(page.at('#statement-lines')).to be_nil
  end

  it 'keeps the opening balance for the month' do
    post '/finance/reconciliation', params: { month: '2026-10', opening: '1.200,00' }

    expect(response).to redirect_to('/finance/reconciliation?month=2026-10')
    expect(current_account.finance_balances.pluck(:competence, :opening_cents))
      .to eq([['2026-10', 120_000]])
    get '/finance/reconciliation', params: { month: '2026-10' }
    expect(page.at('input[name=opening]')['value']).to eq('1.200,00')
  end

  it "reads the month's statement from Drive and explains each line with a document" do
    document('s24', Date.new(2026, 10, 1), 15_000)
    statement_document

    get '/finance/reconciliation', params: { month: '2026-10' }

    expect(drive).to have_received(:download).with(id: 'f1')
    expect(page.at('#statements a[href="https://drive/statement"]')).to be_present

    rows = page.css('#statement-lines tbody tr').map { |row| row.css('td').map { _1.text.squish } }
    expect(rows.first).to eq(['02/10', 'R$ 150,00', 'ANA TESOUREIRA', 'Depósito do S-24 de 01/10'])
    expect(page.at('#statement-lines a[href="https://drive/s24"]')).to be_present
    expect(page.at('#balances').text.squish).to include('Diferença')
  end

  it "opens a locked statement with the account's statement password" do
    current_account.update!(finance_statement_password: '123')
    pdf = class_double(Finance::Pdf).as_stubbed_const(transfer_nested_constants: true)
    allow(pdf).to receive(:text).with(path: anything).and_raise(Finance::Pdf::PasswordError)
    allow(pdf).to receive(:text).with(path: anything, password: '123').and_return(statement)

    statement_document

    get '/finance/reconciliation', params: { month: '2026-10' }

    expect(page.css('#statement-lines tbody tr').size).to eq(4)
  end

  it "still checks the month when one statement can't be opened, saying which one" do
    statement_document
    locked = statement_document(drive_file_id: 'f2', drive_filename: 'com-senha.pdf')
    allow(drive).to receive(:download).with(id: 'f2').and_return('%LOCKED')
    fail_to_open('%LOCKED')

    get '/finance/reconciliation', params: { month: '2026-10' }

    expect(page.css('#statement-lines tbody tr').size).to eq(4)
    expect(page.at("#statements li[data-id='#{locked.id}']").text.squish)
      .to include('com-senha.pdf', 'não consegui abrir: Incorrect password')
  end

  it "changes the month without saving this month's opening balance in the other one" do
    current_account.finance_balances.create!(competence: '2026-10', opening_cents: 120_000)

    get '/finance/reconciliation', params: { month: '2026-10' }

    month_form = page.at('input[name=month][type=month]').ancestors('form').first
    expect(month_form['method']).to eq('get')
    expect(month_form.at('input[name=opening]')).to be_nil
    expect(page.at('input[name=opening]').ancestors('form').first.at('input[name=month]')['value'])
      .to eq('2026-10')
  end

  it 'says so when the opening balance cannot be read' do
    post '/finance/reconciliation', params: { month: '2026-10', opening: 'abc' }

    expect(flash[:error]).to include('abc')
    expect(current_account.finance_balances).to be_empty
  end

  it 'falls back to last month on a month that does not exist' do
    post '/finance/reconciliation', params: { month: '2026-13', opening: '10,00' }
    follow_redirect!

    expect(response).to have_http_status(:ok)
    expect(page.at('h1').text).not_to include('2026-13')
    expect(current_account.finance_balances.pluck(:competence)).not_to include('2026-13')
  end

  it 'names a statement with no line it can read instead of checking against zero' do
    allow(Finance::Pdf).to receive(:text).and_return('Extrato em outro layout')
    old = statement_document(drive_filename: 'antigo.pdf')

    get '/finance/reconciliation', params: { month: '2026-10' }

    expect(page.at("#statements li[data-id='#{old.id}']").text.squish)
      .to include('nenhum lançamento reconhecido')
    expect(page.at('#statement-lines')).to be_nil
    expect(page.at('#balances')).to be_nil
  end
end
