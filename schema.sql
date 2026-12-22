create table products(id text primary key, name text not null, price int not null check(price>=0), old_price int check(old_price>=0), stock int not null default 0 check(stock>=0), image_url text, active boolean not null default true);
create table orders(id bigint generated always as identity primary key, request_id uuid unique not null, name text not null, phone text not null, address text not null, notes text, items jsonb not null default '[]', total int not null default 0, payment text not null default 'Cash on delivery', status text not null default 'New' check(status in('New','Pending','Confirmed','Preparing','Shipped','Delivered','Cancelled')), created_at timestamptz not null default now());
create table admins(user_id uuid primary key references auth.users on delete cascade);
alter table products enable row level security; alter table orders enable row level security; alter table admins enable row level security;
create function is_admin() returns boolean language sql security definer set search_path=public as $$ select exists(select 1 from admins where user_id=auth.uid()) $$;
create policy p_read on products for select using(active or is_admin());
create policy p_admin on products for all using(is_admin()) with check(is_admin());
create policy o_admin on orders for all using(is_admin()) with check(is_admin());

create function place_order(p_request uuid,p_name text,p_phone text,p_address text,p_notes text,p_items jsonb) returns bigint language plpgsql security definer set search_path=public as $$
declare r record; p products; v_items jsonb:='[]'; v_total int:=0; v_id bigint;
begin
 select id into v_id from orders where request_id=p_request; if found then return v_id; end if;
 if coalesce(length(trim(p_name)),0) not between 3 and 80 or coalesce(p_phone,'') !~ '^01[0125][0-9]{8}$' or coalesce(length(trim(p_address)),0) not between 10 and 300 or length(coalesce(p_notes,''))>300 then raise exception 'Please check your details'; end if;
 if coalesce(jsonb_array_length(p_items),0) not between 1 and 20 then raise exception 'Invalid cart'; end if;
 for r in select x->>'id' id, sum((x->>'qty')::int) qty, bool_and(coalesce((x->>'qty')::int,0)>0) ok from jsonb_array_elements(p_items) x group by 1 order by 1 loop
  if not coalesce(r.ok,false) or r.qty>10 then raise exception 'Invalid quantity'; end if;
  update products set stock=stock-r.qty where id=r.id and active and stock>=r.qty returning * into p;
  if not found then raise exception 'A product is out of stock'; end if;
  v_items:=v_items||jsonb_build_object('id',p.id,'name',p.name,'qty',r.qty,'price',p.price); v_total:=v_total+p.price*r.qty;
 end loop;
 insert into orders(request_id,name,phone,address,notes,items,total) values(p_request,trim(p_name),p_phone,trim(p_address),p_notes,v_items,v_total) returning id into v_id;
 return v_id;
end $$;

create function restock() returns trigger language plpgsql security definer set search_path=public as $$
declare x jsonb; d int;
begin
 if (old.status='Cancelled') = (new.status='Cancelled') then return new; end if;
 d:=case when new.status='Cancelled' then 1 else -1 end;
 for x in select * from jsonb_array_elements(new.items) loop update products set stock=stock+d*(x->>'qty')::int where id=x->>'id'; end loop;
 return new;
end $$;
create trigger t_restock before update of status on orders for each row execute function restock();

insert into products(id,name,price,old_price,stock) values('smooth','Black Smooth Card Holder',220,300,10),('saffiano','Black Saffiano Card Holder',220,300,10),('espresso','Espresso Grain Card Holder',220,300,10);
