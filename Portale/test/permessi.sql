-- Prova ad aggirare i permessi. Ogni riga "FALLITO" è un problema di sicurezza.
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
create schema prova; grant usage on schema prova to anon, authenticated, supabase_auth_admin;
create function prova.entra(email text, metodo text default 'otp') returns void language sql as
$$ select set_config('request.jwt.claims', json_build_object('email', email, 'amr', json_build_array(json_build_object('method', metodo)))::text, false) $$;
create function prova.verifica(ok boolean, nome text) returns text language plpgsql as
$$ begin if ok is not true then raise exception 'FALLITO: %', nome; end if; return 'ok   ' || nome; end $$;
-- Esegue un comando che deve essere respinto o non toccare nessuna riga.
create function prova.respinto(comando text, nome text) returns text language plpgsql as $$
declare n int;
begin
  begin execute comando; get diagnostics n = row_count;
  exception when others then return 'ok   ' || nome || '  [' || sqlerrm || ']'; end;
  if n > 0 then raise exception 'FALLITO: %', nome; end if;
  return 'ok   ' || nome || '  [0 righe]';
end $$;

set role authenticated;
select prova.entra('io@studio.it');
insert into portal_clients values ('aaaaaaaa-0000-0000-0000-000000000000','Alfa'),('bbbbbbbb-0000-0000-0000-000000000000','Beta');
insert into portal_access (client_id,email) values ('aaaaaaaa-0000-0000-0000-000000000000','a@alfa.it'),('bbbbbbbb-0000-0000-0000-000000000000','b@beta.it');
insert into portal_posts (id,client_id,title,status,preview_path) values
 ('a1000000-0000-0000-0000-000000000000','aaaaaaaa-0000-0000-0000-000000000000','Reel Alfa','sent','a1/x.mp4'),
 ('b1000000-0000-0000-0000-000000000000','bbbbbbbb-0000-0000-0000-000000000000','Reel Beta','sent','b1/x.mp4');
insert into storage.objects (bucket_id,name) values ('previews','a1/x.mp4'),('previews','b1/x.mp4'),('previews','a1/vecchio.mp4');
reset role; insert into storage.objects (bucket_id,name) values ('altro','a1/x.mp4'); set role authenticated;
select prova.verifica((select count(*)=2 from portal_posts),'titolare vede tutto');

select prova.verifica(portal_is_owner(),'titolare riconosciuto');
select prova.entra('A@alfa.it');
select prova.verifica(not portal_is_owner(),'A non è titolare');
select prova.verifica((select array_agg(title)=array['Reel Alfa'] from portal_posts),'cliente A vede solo i suoi contenuti');
select prova.verifica((select array_agg(name)=array['Alfa'] from portal_clients),'cliente A non vede il nome degli altri clienti');
select prova.verifica((select count(*)=0 from portal_posts where id='b1000000-0000-0000-0000-000000000000'),'A cerca un contenuto di B per id');
select prova.verifica((select array_agg(bucket_id||name)=array['previewsa1/x.mp4'] from storage.objects),'A apre solo il suo video attuale');
select prova.verifica((select count(*)=0 from portal_access),'A non vede gli indirizzi con accesso');
select prova.respinto($$insert into portal_access(client_id,email) values('bbbbbbbb-0000-0000-0000-000000000000','a@alfa.it')$$,'A si dà accesso a B');
select prova.respinto($$update portal_access set client_id='bbbbbbbb-0000-0000-0000-000000000000'$$,'A sposta il suo accesso');
select prova.respinto($$update portal_posts set client_id='bbbbbbbb-0000-0000-0000-000000000000'$$,'A modifica un contenuto');
select prova.respinto($$update portal_posts set preview_path='b1/x.mp4'$$,'A punta il video di B');
select prova.respinto($$delete from portal_posts$$,'A cancella contenuti');
select prova.respinto($$insert into storage.objects(bucket_id,name) values('previews','a1/z.mp4')$$,'A carica file');
select prova.respinto($$delete from storage.objects$$,'A cancella video');
select prova.respinto($$insert into private.owners values('a@alfa.it')$$,'A si fa titolare');
select prova.respinto($$select * from private.owners$$,'A legge i titolari');
select prova.respinto($$select public.solo_invitati('{"user":{"email":"b@beta.it"}}')$$,'A scopre chi è invitato');
select prova.respinto($$insert into portal_feedback(post_id,post_version,kind) values('b1000000-0000-0000-0000-000000000000',1,'approved')$$,'A approva al posto di B');
select prova.respinto($$insert into portal_feedback(post_id,post_version,kind,author_email) values('a1000000-0000-0000-0000-000000000000',1,'approved','b@beta.it')$$,'A firma come un altro');
select prova.respinto($$insert into portal_feedback(post_id,post_version,kind) values('a1000000-0000-0000-0000-000000000000',9,'approved')$$,'A approva una versione inesistente');
select prova.respinto($$insert into portal_feedback(post_id,post_version,kind,comment) values('a1000000-0000-0000-0000-000000000000',1,'changes','  ')$$,'modifiche senza spiegazione');
insert into portal_feedback(post_id,post_version,kind,comment) values('a1000000-0000-0000-0000-000000000000',1,'changes','Taglia la fine');
select prova.verifica((select author_email='a@alfa.it' from portal_feedback),'A risponde, firmato dal database');
select prova.respinto($$update portal_feedback set kind='approved'$$,'A riscrive una risposta');
select prova.respinto($$delete from portal_feedback$$,'A cancella una risposta');

select prova.entra('b@beta.it');
select prova.verifica((select count(*)=0 from portal_feedback),'B non vede le risposte di A');

select prova.entra('a@alfa.it','password');
select prova.verifica((select count(*)=0 from portal_posts),'sessione con password: non vede nulla');
select prova.entra('io@studio.it','password');
select prova.verifica((select count(*)=0 from portal_posts),'titolare con password: non vede nulla');
select prova.entra('estraneo@x.it');
select prova.verifica((select count(*)=0 from portal_posts)and(select count(*)=0 from portal_clients)and(select count(*)=0 from storage.objects),'account non invitato: non vede nulla');
select set_config('request.jwt.claims','{"amr":[{"method":"otp"}],"email":""}',false);
select prova.verifica((select count(*)=0 from portal_posts),'email vuota: non vede nulla');
select set_config('request.jwt.claims','{"amr":"otp","email":"a@alfa.it"}',false);
select prova.verifica((select count(*)=0 from portal_posts),'sessione malformata: non vede nulla');
select set_config('request.jwt.claims','',false);
select prova.verifica((select count(*)=0 from portal_posts),'nessuna identità: non vede nulla');
reset role; set role anon;
select prova.respinto('select * from portal_posts','visitatore: contenuti');
select prova.respinto('select * from portal_access','visitatore: accessi');
select prova.respinto('select * from portal_feedback','visitatore: risposte');
select prova.respinto('select * from storage.objects','visitatore: video');
select prova.respinto($$select public.solo_invitati('{}')$$,'visitatore: elenco invitati');
reset role; set role authenticated;

select prova.entra('io@studio.it');
update portal_posts set title='Nuovo titolo' where id='a1000000-0000-0000-0000-000000000000';
select prova.verifica((select version=1 from portal_posts where id='a1000000-0000-0000-0000-000000000000'),'cambio titolo: stessa versione');
update portal_posts set preview_path='a1/y.mp4', version=1 where id='a1000000-0000-0000-0000-000000000000';
select prova.verifica((select version=2 from portal_posts where id='a1000000-0000-0000-0000-000000000000'),'video nuovo: versione nuova, approvazione da rifare');
select prova.verifica((select comment='Taglia la fine' from portal_feedback),'titolare legge le risposte');
delete from portal_access where email='a@alfa.it';
select prova.entra('a@alfa.it');
select prova.verifica((select count(*)=0 from portal_posts)and(select count(*)=0 from portal_feedback)and(select count(*)=0 from storage.objects),'accesso tolto: effetto immediato, anche con la sessione aperta');
reset role; set role supabase_auth_admin;
select prova.verifica(public.solo_invitati('{"user":{"email":"B@beta.it"}}')='{}','invitato può registrarsi');
select prova.verifica(public.solo_invitati('{"user":{"email":"z@z.it"}}') ? 'error','sconosciuto non può registrarsi');
