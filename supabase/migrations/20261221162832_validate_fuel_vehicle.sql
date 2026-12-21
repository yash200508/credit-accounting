-- Preserve historical bills. Validate new plates and explicit edits at the
-- storage boundary, including writes made through the station RPC.
create function app_private.check_fuel_vehicle() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  plate text := nullif(upper(btrim(new.vehicle) collate "C"), '');
begin
  if plate is null then
    if tg_table_name = 'bunk_requests' or to_jsonb(new)->>'method' = 'CREDIT' then
      raise exception 'BUNK_VEHICLE_REQUIRED';
    end if;
  elsif length(plate) > 32
     or plate collate "C" !~ '^[A-Z0-9]+([ -]+[A-Z0-9]+)*$'
     or translate(plate, ' -', '') collate "C" !~ '^([A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$' then
    raise exception 'BUNK_VEHICLE_INVALID';
  end if;
  new.vehicle := plate;
  return new;
end;
$$;

revoke all on function app_private.check_fuel_vehicle() from public, anon, authenticated, service_role;

create trigger check_fuel_vehicle before insert or update of vehicle
  on app_private.bunk_requests for each row execute function app_private.check_fuel_vehicle();
create trigger check_fuel_vehicle before insert or update of vehicle, method
  on app_private.bunk_bills for each row execute function app_private.check_fuel_vehicle();
