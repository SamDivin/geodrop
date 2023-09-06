'use client';
import {useEffect,useState} from 'react';
export type User={id:string;name:string;role:string};
export function useStudio(slug:string){const [user,setUser]=useState<User|null>(null),[ready,setReady]=useState(false),[message,setMessage]=useState(''),[busy,setBusy]=useState(false);
 const base='/apps/'+slug+'/api';
