import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,mkdirSync,rmSync,writeFileSync,symlinkSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {findSqlite} from './p07_restore_match.mjs';
const tables=Array.from({length:25},(_,i)=>'hr_table_'+i);
const appSql=tables.map(t=>`CREATE TABLE ${t}(id INTEGER);`).join('');
function setup(t){const root=mkdtempSync(join(tmpdir(),'p07-select-'));t.after(()=>rmSync(root,{recursive:true,force:true}));return root;}
function db(root,name,sql){const file=join(root,name);const d=new DatabaseSync(file);try{d.exec(sql);}finally{d.close();}return file;}
test('find app DB among runtime metadata, partial tables and nested directories',t=>{const r=setup(t),sub=join(r,'v3');mkdirSync(sub);db(r,'meta.sqlite','CREATE TABLE metadata(id INTEGER)');db(r,'partial.sqlite','CREATE TABLE hr_table_0(id INTEGER)');const target=db(sub,'app.sqlite',appSql);assert.equal(findSqlite(r,tables),target);});
test('no exact match rejects rather than guessing',t=>{const r=setup(t);db(r,'extra.sqlite',appSql+'CREATE TABLE hr_extra(id INTEGER)');assert.throws(()=>findSqlite(r,tables),/RESTORE_APP_SQLITE_NOT_FOUND/);});
test('two matching application databases rejected',t=>{const r=setup(t);db(r,'one.sqlite',appSql);db(r,'two.sqlite',appSql);assert.throws(()=>findSqlite(r,tables),/RESTORE_APP_SQLITE_AMBIGUOUS/);});
test('unreadable candidate rejected',t=>{const r=setup(t);db(r,'one.sqlite',appSql);writeFileSync(join(r,'broken.sqlite'),'not a sqlite database');assert.throws(()=>findSqlite(r,tables),/RESTORE_SQLITE_CANDIDATE_UNREADABLE/);});
test('symbolic link rejected',t=>{const r=setup(t);const target=db(r,'one.sqlite',appSql);symlinkSync(target,join(r,'link.sqlite'));assert.throws(()=>findSqlite(r,tables),/RESTORE_LINK_NOT_ALLOWED/);});
