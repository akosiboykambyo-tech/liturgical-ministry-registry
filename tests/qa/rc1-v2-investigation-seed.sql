-- Synthetic people only. Runs before the release candidate is applied.
INSERT INTO auth.users(id,email,email_confirmed_at) VALUES
 ('a0000000-0000-0000-0000-000000000001','secretary@example.invalid',now()),
 ('a0000000-0000-0000-0000-000000000002','cowl@example.invalid',now()),
 ('a0000000-0000-0000-0000-000000000003','curia@example.invalid',now()),
 ('a0000000-0000-0000-0000-000000000004','backup@example.invalid',now()),
 ('a0000000-0000-0000-0000-000000000005','ordinary@example.invalid',now());
INSERT INTO storage.buckets(id,name,public) VALUES('member-documents','member-documents',false) ON CONFLICT(id) DO UPDATE SET public=false;
INSERT INTO registry_private.registration_administrators(user_id,active) VALUES('a0000000-0000-0000-0000-000000000001',true);
INSERT INTO public.fs_staff_grants(user_id,role_code,granted_by,authorization_reference) VALUES
 ('a0000000-0000-0000-0000-000000000002','cowl_financial_workspace_viewer','a0000000-0000-0000-0000-000000000001','Synthetic approval'),
 ('a0000000-0000-0000-0000-000000000003','curia_financial_workspace_viewer','a0000000-0000-0000-0000-000000000001','Synthetic approval');
INSERT INTO public.members(id,first_name,last_name,parish,ministries,service_year) VALUES
 ('b0000000-0000-0000-0000-000000000001','Marisol','Santoverde','Synthetic Parish A',ARRAY['Mother Butler Guild'],2026),
 ('b0000000-0000-0000-0000-000000000002','Benigno','Halimbawa','Synthetic Parish A',ARRAY['Mother Butler Guild'],2026);
INSERT INTO public.member_ministries(member_id,ministry,status) SELECT id,'Mother Butler Guild','Pending Verification' FROM public.members ON CONFLICT DO NOTHING;
