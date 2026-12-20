-- Emails hello@senylabs.io whenever the Work with us form adds a row to
-- public.inquiries. Runs in Supabase project jayytlyejlvilxyvoghi.
--
-- Needs a Resend API key (sending access, senylabs.io verified) saved in
-- Supabase Vault under the name resend_api_key. Never put the key in this file.
--
-- Sending is queued by pg_net after the row is committed. A failure here never
-- blocks the inquiry from being saved. Resend's responses are kept for about
-- six hours in net._http_response.

create extension if not exists pg_net;

create or replace function public.email_new_inquiry()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  api_key text;
  payload jsonb;
begin
  select decrypted_secret into api_key
  from vault.decrypted_secrets
  where name = 'resend_api_key';

  if api_key is null then
    raise warning 'inquiry %: resend_api_key is not in Vault, no email sent', new.id;
    return new;
  end if;

  payload := jsonb_build_object(
    'from', 'Seny Labs site <inquiries@senylabs.io>',
    'to', jsonb_build_array('hello@senylabs.io'),
    'subject', 'Project inquiry from '
      || left(regexp_replace(new.name, '[[:cntrl:]]+', ' ', 'g'), 100),
    'text', concat_ws(E'\n',
      'Name: ' || new.name,
      'Email: ' || new.email,
      'Company: ' || new.company,
      'Needs: ' || new.kind,
      '',
      new.message)
  );

  -- Resend rejects the whole email if reply_to is malformed.
  if new.email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' then
    payload := payload || jsonb_build_object('reply_to', new.email);
  end if;

  perform net.http_post(
    url := 'https://api.resend.com/emails',
    body := payload,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || api_key
    ),
    timeout_milliseconds := 10000
  );

  return new;
exception when others then
  raise warning 'inquiry %: email alert failed: %', new.id, sqlerrm;
  return new;
end;
$$;

revoke execute on function public.email_new_inquiry() from public, anon, authenticated;

drop trigger if exists email_new_inquiry on public.inquiries;
create trigger email_new_inquiry
  after insert on public.inquiries
  for each row execute function public.email_new_inquiry();
